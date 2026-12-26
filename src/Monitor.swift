import Foundation
import SQLite3

let fs = FileManager.default
let uuidPattern = "[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}"
func capture(_ s:String,_ pattern:String) -> String? {
    guard let r = try? NSRegularExpression(pattern:pattern,options:[.anchorsMatchLines]),
          let m = r.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)),
          let range = Range(m.range(at:1),in:s) else { return nil }
    return String(s[range])
}
func query(_ url:URL,_ sql:String) -> [[String]]? {
    // Never create a database. Reopen for each snapshot to see WAL updates.
    for source in [url.path, url.absoluteString+"?immutable=1"] {
        var db:OpaquePointer?
        let code = sqlite3_open_v2(source,&db,SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,nil)
        defer { sqlite3_close(db) }
        guard code == SQLITE_OK else { continue }
        sqlite3_busy_timeout(db,100)
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else {continue}
        defer { sqlite3_finalize(stmt) }
        var rows = [[String]]()
        var next = sqlite3_step(stmt)
        while next == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(stmt)).map{ i in
                sqlite3_column_text(stmt,i).map{String(cString:$0)} ?? ""
            })
            next = sqlite3_step(stmt)
        }
        if next == SQLITE_DONE {return rows}
    }
    return nil
}
func readEdges(_ url:URL,head:Int,tail:Int) -> Data? {
    guard let f = try? FileHandle(forReadingFrom:url) else {return nil}
    defer {try? f.close()}
    do {
        let size = try f.seekToEnd()
        try f.seek(toOffset:0)
        if size <= head+tail {return try f.read(upToCount:head+tail)}
        var data = try f.read(upToCount:head) ?? Data()
        if let index = data.lastIndex(of:10) {data.removeSubrange((index+1)...)}
        try f.seek(toOffset:size-UInt64(tail))
        if let end = try f.read(upToCount:tail),let i=end.firstIndex(of:10) {data.append(end[(i+1)...])}
        return data
    } catch {return nil}
}
struct Stamp:Equatable {
    let modified:Double, size:Int
    init?(_ f:URL) {
        guard let a=try? fs.attributesOfItem(atPath:f.path),a[.type] as? FileAttributeType == .typeRegular else {return nil}
        modified=(a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        size=a[.size] as? Int ?? 0
    }
}
struct TaskLog {
    var id:String, conversation:String, number:String, url:URL, modified:Double
    var code:Int?, error="", cwd="", model="", version=""
    init?(_ url:URL, _ ag:String,_ stamp:Stamp) {
        guard let data=readEdges(url,head:16384,tail:131072) else {return nil}
        let raw=String(decoding:data,as:UTF8.self).replacingOccurrences(of:"\r",with:"")
        let header=String(raw.prefix(12000))
        guard let version=capture(header,#"^OpenAI Codex v([^\n]+)"#),
              let id=capture(header,"^session id: ("+uuidPattern+")\\s*$") else {return nil}
        self.id=id.lowercased()
        self.url=url
        self.version=version
        conversation=ag
        number=String(url.deletingPathExtension().lastPathComponent.dropFirst(5))
        modified=stamp.modified
        cwd=capture(header,#"^workdir: (.+)$"#) ?? ""
        model=capture(header,#"^model: (.+)$"#) ?? ""
        for line in raw.split(separator:"\n").reversed() {
            if line.hasPrefix("[codex-receipt] "), code == nil,
               let exit=capture(String(line),#"\bexit=(\d+)\b"#) {code=Int(exit)}
            if line.hasPrefix("ERROR: "),error.isEmpty {error=String(line.dropFirst(7).prefix(300))}
            if code != nil && !error.isEmpty {break}
        }
    }
}
typealias Dict = [String:Any]
func dictionary(_ a:Any?) -> Dict {a as? Dict ?? [:]}
func str(_ a:Any?) -> String {a as? String ?? ""}
func number(_ a:Any?) -> Int { (a as? NSNumber)?.intValue ?? 0 }
let parser:ISO8601DateFormatter = {
    let d=ISO8601DateFormatter()
    d.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return d
}()
let shortParser=ISO8601DateFormatter()
func epoch(_ a:Any?) -> Double {
    let s=str(a)
    return (parser.date(from:s) ?? shortParser.date(from:s))?.timeIntervalSince1970 ?? 0
}
struct Event:Codable {
    var time:Double, type:String, text:String
}
func promptText(_ a:Dict) -> String? {
    let p=dictionary(a["payload"])
    if str(a["type"])=="event_msg",str(p["type"])=="user_message" {return p["message"] as? String}
    guard str(a["type"])=="response_item",str(p["role"])=="user",str(p["type"])=="message" else {return nil}
    let raw=(p["content"] as? [Dict] ?? []).compactMap{$0["text"] as? String}.joined(separator:"\n")
    let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !text.isEmpty,!text.hasPrefix("<environment_context>"),!text.hasPrefix("<permissions "),!text.hasPrefix("# AGENTS.md instructions for ") else {return nil}
    return raw
}
// The first user message can straddle the bounded event preview or lie outside it.
func firstPrompt(_ url:URL) -> String {
    guard let f=fopen(url.path,"r") else {return ""}
    var buf:UnsafeMutablePointer<CChar>?
    var capacity=0
    defer {free(buf);fclose(f)}
    while true {
        let n=getline(&buf,&capacity,f)
        guard n>0,let line=buf else {return ""}
        if let a=(try? JSONSerialization.jsonObject(with:Data(bytes:line,count:n))) as? Dict,
           let msg=promptText(a),!msg.isEmpty {return msg}
    }
}
struct Session:Codable {
    var id="", conversation="", group="", task="", title="", model="", cwd="", effort="", version=""
    var state="unknown", issue="", output="", source="", tool=""
    var start=0.0, last=0.0, end=0.0, quotaTime=0.0
    var code:Int?, pid:Int?, input:Int?, cached:Int?, out:Int?, total:Int?, context:Int?, limit:Int?
    var weekly:Int?, short:Int?, weeklyReset:Int?, shortReset:Int?
    var events=[Event]()
    var truncated=false
    var hasLog=false
    var hasTask=false
    mutating func usage(_ u:Dict) {
        guard u["total_tokens"] != nil else {return}
        input=number(u["input_tokens"]);cached=number(u["cached_input_tokens"])
        out=number(u["output_tokens"]);total=number(u["total_tokens"])
    }
    mutating func parse(_ url:URL) {
        guard let data=readEdges(url,head:512*1024,tail:3*1024*1024) else {return}
        hasLog=true
        truncated=(Stamp(url)?.size ?? 0)>data.count
        if truncated {title=firstPrompt(url)}
        var pending=[String:String]()
        for line in data.split(separator:10) {
            guard let a=(try? JSONSerialization.jsonObject(with:Data(line))) as? Dict else {continue}
            let p=dictionary(a["payload"]), kind=str(a["type"]), t=str(p["type"])
            if kind=="world_state" || (kind=="event_msg" && t=="item_completed") {continue}
            if title.isEmpty,let msg=promptText(a) {title=msg}
            let time=epoch(a["timestamp"])
            last=max(time,last)
            func add(_ type:String,_ text:String) {
                if !text.isEmpty {events.append(Event(time:time,type:type,text:String(text.prefix(2500))))}
            }
            switch kind {
            case "session_meta":
                start=epoch(p["timestamp"])
                if start==0 {start=time}
                cwd=str(p["cwd"]);version=str(p["cli_version"])
            case "turn_context":
                model=str(p["model"]);effort=str(p["effort"])
            case "token_usage_record":
                usage(dictionary(p["thread_token_usage"]))
            case "response_item":
                if t=="message" {
                    let msg=(p["content"] as? [Dict] ?? []).map{str($0["text"])}.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
                    if str(p["role"])=="assistant" {
                        if str(p["phase"])=="final_answer" {output=String(msg.prefix(80000))}
                        else {add("message",msg)}
                    }
                } else if ["function_call","custom_tool_call","local_shell_call"].contains(t) {
                    let name=String(str(p["name"]).prefix(80))
                    tool=name.isEmpty ? "shell" : name
                    pending[str(p["call_id"])]=tool
                    add("call",tool)
                } else if ["function_call_output","custom_tool_call_output"].contains(t) {
                    let name=pending.removeValue(forKey:str(p["call_id"])) ?? tool
                    tool=pending.values.first ?? ""
                    add("return",name)
                }
            case "event_msg":
                switch t {
                case "task_started","turn_started":
                    end=0;state="unknown";issue="";output="";pending.removeAll();tool=""
                    add("start","开始执行")
                case "task_complete","turn_complete":
                    state="done";end=time;tool=""
                    if let value=p["last_agent_message"] as? String,!value.isEmpty {output=String(value.prefix(80000))}
                    add("done","本轮结束")
                case "turn_aborted","task_aborted":
                    state="aborted";end=time;add("error","本轮已中止")
                case "error":
                    issue=String(str(p["message"]).prefix(360));state="failed";add("error",issue)
                case "agent_message":
                    if output.isEmpty {output=String(str(p["message"]).prefix(80000))}
                case "token_count":
                    let info=dictionary(p["info"]),rates=dictionary(p["rate_limits"])
                    usage(dictionary(info["total_token_usage"]))
                    if let window=info["model_context_window"] as? Int {limit=window}
                    if let n=dictionary(info["last_token_usage"])["total_tokens"] as? Int {context=n}
                    for key in ["primary","secondary"] {
                        let r=dictionary(rates[key])
                        guard r["used_percent"] != nil else {continue}
                        switch number(r["window_minutes"]) {
                        case 300: short=number(r["used_percent"]);shortReset=number(r["resets_at"]);quotaTime=time
                        case 10080: weekly=number(r["used_percent"]);weeklyReset=number(r["resets_at"]);quotaTime=time
                        default:break
                        }
                    }
                default:break
                }
            default:break
            }
        }
        if events.count>200 {truncated=true;events=Array(events.suffix(200))}
    }
    mutating func resolve(_ taskLog:TaskLog?,_ process:Int?,now:Double) {
        pid=process
        if let t=taskLog {
            hasTask=true;conversation=t.conversation;task=t.number;code=t.code
            if cwd.isEmpty {cwd=t.cwd}
            if model.isEmpty {model=t.model}
            if version.isEmpty {version=t.version}
            if last==0 {last=t.modified}
            if issue.isEmpty && state != "done" {issue=t.error}
            if let exit=t.code {
                if exit != 0 {
                    state="failed"
                    if !t.error.isEmpty {issue=t.error}
                } else if state != "aborted" {state="done";issue=""}
                if end==0 {end=t.modified}
                return
            }
        }
        if state=="done" || state=="aborted" {return}
        if process != nil {state="live";end=0}
        else if state != "failed", now-max(last,taskLog?.modified ?? 0)<12 {state="recent"}
    }
}

func run(_ executable:String,_ args:[String]) -> String? {
    let p=Process(), pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:executable);p.arguments=args
    p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
    do {try p.run()} catch {return nil}
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus==0 || !data.isEmpty ? String(decoding:data,as:UTF8.self) : nil
}
struct Live {
    var ag=false, available=false, pending=0
    var ids=[String:Int](), paths=[String:URL]()
    init(ps:String?,files:([Int])->String?) {
        guard let ps=ps else {return}
        available=true
        var parents=[Int:Int](), roots=Set<Int>(), cli=[Int]()
        for line in ps.split(separator:"\n") {
            let cols=line.split(separator:" ",maxSplits:2,omittingEmptySubsequences:true)
            guard cols.count==3,let pid=Int(cols[0]),let parent=Int(cols[1]) else {continue}
            let cmd=cols[2].trimmingCharacters(in:.whitespaces)
            parents[pid]=parent
            if cmd.contains("/Antigravity.app/Contents/") || cmd=="Antigravity" || cmd.contains("/.gemini/antigravity/bin/") {roots.insert(pid)}
            if cmd.hasSuffix("/codex") || cmd=="codex" || cmd.hasSuffix("/codex-aarch64-apple-darwin") {cli.append(pid)}
        }
        ag = !roots.isEmpty
        let matches=cli.filter { pid in
            var current=pid
            for _ in 0..<48 {
                if roots.contains(current) {return true}
                guard let parent=parents[current],parent>1 else {break}
                current=parent
            }
            return false
        }
        guard !matches.isEmpty else {return}
        pending=matches.count
        guard let listing=files(matches) else {available=false;return}
        var pid=0
        for line in listing.split(separator:"\n") {
            if line.first=="p" {pid=Int(line.dropFirst()) ?? 0}
            guard matches.contains(pid),line.first=="n",line.hasSuffix(".jsonl") || line.hasSuffix(".lock") else {continue}
            let path=String(line.dropFirst())
            if path.contains("/sessions/rollout-") || path.contains("/rollout-") {
                if let id=capture(path,"-("+uuidPattern+")\\.jsonl$") {ids[id]=pid;paths[id]=URL(fileURLWithPath:path)}
            } else if let id=capture(path,"/thread-writer-locks/("+uuidPattern+")\\.lock$") {ids[id]=pid}
        }
        pending=matches.count-Set(ids.values).count
    }
    static func detect() -> Live {
        Live(ps:run("/bin/ps",["-axo","pid=,ppid=,comm="])) { pids in
            run("/usr/sbin/lsof",["-nP","-p",pids.map(String.init).joined(separator:","),"-Fpn"])
        }
    }
}
struct Snapshot:Codable {
    var sessions=[Session](),ag=false,available=false,pending=0,warning=""
    var time=Date().timeIntervalSince1970
}
class Monitor {
    let ag:URL, codex:URL
    var tasks=[URL:(Stamp,TaskLog?)](), cached=[URL:(Stamp,Session)]()
    var observed=[String:URL](),known=Set<String>()
    var links=[String:[String:URL]]()
    var titles=[String:String](),lastLabels=0.0
    init(home:URL=fs.homeDirectoryForCurrentUser,custom:URL?=nil) {
        ag=home.appendingPathComponent(".gemini/antigravity")
        codex=custom ?? home.appendingPathComponent(".codex")
    }
    func list(_ url:URL) -> [URL] {
        (try? fs.contentsOfDirectory(at:url,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
    }
    func scan(_ live:Live) -> Snapshot {
        var frame=Snapshot()
        frame.ag=live.ag;frame.available=live.available;frame.pending=live.pending
        let brain=ag.appendingPathComponent("brain")
        if !fs.isReadableFile(atPath:brain.path) {frame.warning="无法读取 Antigravity 的 brain 目录，请检查本机权限。"}
        var logs=[String:TaskLog]()
        var found=Set<URL>()
        for folder in list(brain) where UUID(uuidString:folder.lastPathComponent) != nil {
            let dir=folder.appendingPathComponent(".system_generated/tasks")
            for f in list(dir) where f.pathExtension=="log" && f.lastPathComponent.hasPrefix("task-") {
                guard let stamp=Stamp(f) else {continue}
                found.insert(f)
                if tasks[f]?.0 != stamp {tasks[f]=(stamp,TaskLog(f,folder.lastPathComponent,stamp))}
                if let t=tasks[f]?.1,t.modified >= (logs[t.id]?.modified ?? 0) {logs[t.id]=t}
            }
        }
        tasks=tasks.filter{found.contains($0.key)}
        known.formUnion(live.ids.keys)
        observed.merge(live.paths){_,new in new}
        let ids=Set(logs.values.sorted{$0.modified>$1.modified}.prefix(200).map{$0.id}).union(known)
        if frame.time-lastLabels>30 || !Set(logs.values.map{$0.conversation}).isSubset(of:Set(titles.keys)) {
            let table=query(ag.appendingPathComponent("conversation_summaries.db"),"SELECT conversation_id,substr(title,1,120) FROM conversation_summaries")
            for row in table ?? [] {titles[row[0]]=row[1]}
            lastLabels=frame.time
        }
        var paths=observed
        var prompts=[String:String]()
        if !ids.isEmpty {
            let database=list(codex).filter{$0.lastPathComponent.hasPrefix("state_") && $0.pathExtension=="sqlite"}.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending}.first
            let keys=ids.filter{UUID(uuidString:$0) != nil}.map{"'\($0)'"}.joined(separator:",")
            if let db=database,let table=query(db,"SELECT id,rollout_path,coalesce(nullif(first_user_message,''),title) FROM threads WHERE id IN (\(keys))") {
                for row in table {
                    if row[1].hasPrefix(codex.path+"/sessions/") && row[1].hasSuffix(row[0]+".jsonl") {paths[row[0]]=URL(fileURLWithPath:row[1])}
                    prompts[row[0]]=row[2]
                }
            }
        }
        let day=DateFormatter();day.locale=Locale(identifier:"en_US_POSIX");day.dateFormat="yyyy/MM/dd"
        var checked=Set<String>()
        for id in ids where paths[id]==nil {
            let date=Date(timeIntervalSince1970:logs[id]?.modified ?? frame.time)
            for offset in [0,-86400,86400] {
                let key=day.string(from:date.addingTimeInterval(TimeInterval(offset)))
                guard checked.insert(key).inserted else {continue}
                for file in list(codex.appendingPathComponent("sessions/"+key)) where file.lastPathComponent.hasPrefix("rollout-") && file.pathExtension=="jsonl" {
                    let name=String(file.deletingPathExtension().lastPathComponent.suffix(36))
                    if ids.contains(name) {paths[name]=file}
                }
            }
        }
        links.removeAll()
        var used=Set<URL>()
        for id in ids {
            var s=Session()
            if let file=paths[id],let stamp=Stamp(file) {
                used.insert(file)
                if let pair=cached[file],pair.0==stamp {s=pair.1}
                else {s.parse(file);cached[file]=(stamp,s)}
                links[id,default:[:]]["log"]=file
            }
            s.id=id
            let task=logs[id]
            if let t=task {links[id,default:[:]]["task"]=t.url}
            s.resolve(task,live.ids[id],now:frame.time)
            s.group=titles[s.conversation] ?? (s.conversation.isEmpty ? "Antigravity 进程" : String(s.conversation.prefix(8)))
            s.source=task==nil ? "进程关联" : "任务日志"
            if s.title.isEmpty,let value=prompts[id],!value.isEmpty {s.title=value}
            if s.start==0 {s.start=s.last}
            frame.sessions.append(s)
        }
        cached=cached.filter{used.contains($0.key)}
        frame.sessions.sort { ($0.state=="live" ? 1:0,$0.start,$0.id) > ($1.state=="live" ? 1:0,$1.start,$1.id) }
        return frame
    }
}
