import Foundation
@main
struct Tests {
    static func main() throws {
        let home=fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let monitor=Monitor(home:home)
        let convo=UUID().uuidString
        let tasks=monitor.ag.appendingPathComponent("brain/"+convo+"/.system_generated/tasks")
        let logs=monitor.codex.appendingPathComponent("sessions/2026/12/24")
        for folder in [tasks,logs] {try fs.createDirectory(at:folder,withIntermediateDirectories:true)}
        defer {try? fs.removeItem(at:home)}
        let a=UUID().uuidString.lowercased(),b=UUID().uuidString.lowercased()
        let ps="""
          20     1 /Applications/Antigravity.app/Contents/MacOS/Antigravity
          21    20 /bin/bash
          22    21 /Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex
          23    21 /opt/homebrew/bin/codex
          24     1 /Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex
        """
        func task(_ i:Int,_ id:String,_ extra:String="") throws {
            try "OpenAI Codex v1.2\nmodel: example\nsession id: \(id)\n\(extra)".write(to:tasks.appendingPathComponent("task-\(i).log"),atomically:true,encoding:.utf8)
        }
        func log(_ id:String,_ suffix:String="") throws -> URL {
            let path=logs.appendingPathComponent("rollout-x-\(id).jsonl")
            let lines="""
            {"timestamp":"2026-12-24T00:00:00.000Z","type":"session_meta","payload":{"id":"\(id)","cwd":"/tmp"}}
            {"timestamp":"2026-12-24T00:00:01.000Z","type":"event_msg","payload":{"type":"task_started"}}
            {"timestamp":"2026-12-24T00:00:02.000Z","type":"response_item","payload":{"type":"custom_tool_call","name":"exec","call_id":"x"}}
            \(suffix)
            """
            try lines.write(to:path,atomically:true,encoding:.utf8)
            return path
        }
        let x=try log(a,"{\"partial\":"),y=try log(b)
        try task(1,a);try task(2,b)
        let live=Live(ps:ps) { pids in
            precondition(pids == [22,23])
            return "p22\nn\(x.path)\np23\nn\(y.path)\n"
        }
        precondition(live.ids[a]==22 && live.ids[b]==23 && live.pending==0)
        let initial=monitor.scan(live)
        precondition(initial.sessions.count==2 && initial.sessions.allSatisfy{$0.state=="live" && $0.tool=="exec" && $0.conversation==convo})
        let done=#"{"timestamp":"2026-12-24T00:01:00.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"finished"}}"#
        _=try log(a,done);_=try log(b,done)
        try task(1,a,"[codex-receipt] exit=0 session=rollout-x-\(b).jsonl")
        try task(2,b,"ERROR: example\n[codex-receipt] exit=1 session=rollout-x-\(a).jsonl")
        let final=monitor.scan(Live(ps:""){_ in nil})
        precondition(final.sessions.first{$0.id==a}?.state=="done" && final.sessions.first{$0.id==a}?.output=="finished")
        precondition(final.sessions.first{$0.id==b}?.state=="failed")
        let third=UUID().uuidString.lowercased()
        let z=try log(third)
        let process=Live(ps:ps){_ in "p22\nn\(z.path)\n"}
        let extra=monitor.scan(process)
        precondition(extra.pending==1 && extra.sessions.first{$0.id==third}?.state=="live")
        var lost=Session();lost.last=10
        lost.resolve(nil,nil,now:14);precondition(lost.state=="recent")
        var stale=Session();stale.last=10
        stale.resolve(nil,nil,now:30);precondition(stale.state=="unknown")
        let prompt=String(repeating:"中文 & <text> 🧪\n",count:260000)+"最后一行\n"
        let record:Dict=["type":"response_item","payload":["type":"message","role":"user","content":[["text":prompt]]]]
        let file=home.appendingPathComponent("long.jsonl")
        try JSONSerialization.data(withJSONObject:record).write(to:file)
        var longSession=Session()
        longSession.parse(file)
        precondition(longSession.truncated && longSession.title==prompt)
        print("PASS: complete prompt",prompt.utf8.count,"bytes")
        print("PASS: process ancestry, concurrent workers, incomplete JSON, receipt precedence, missing and stale logs")
    }
}
