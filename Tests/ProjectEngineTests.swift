import Foundation
import Darwin

@main
struct ProjectEngineTests {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let executable = root.appendingPathComponent("fake")
        let script = #"""
        #!/usr/bin/python3
        import json, os, pathlib, signal, subprocess, sys, time
        root = pathlib.Path(__file__).parent
        args = sys.argv[1:]
        def option(name): return args[args.index(name)+1]
        prompt = sys.stdin.read()
        assert 'UNTRUSTED' in prompt and 'synthetic' in prompt and 'synthetic' not in str(args)
        assert 'sk-1234567890123456789' not in prompt
        assert os.stat('.').st_mode & 0o077 == 0
        assert 'ANTHROPIC_API_KEY' not in os.environ and 'OPENAI_API_KEY' not in os.environ
        claude = '-p' in args
        if claude:
            assert option('--tools') == '' and option('--permission-mode') == 'dontAsk'
            mail = 'Only search Gmail' in prompt
            assert option('--setting-sources') == ('user' if mail else '') and option('--permission-prompts') == 'none'
            assert all(flag in args for flag in ('--disable-slash-commands','--no-session-persistence'))
            assert mail or all(flag in args for flag in ('--restricted','--safe-mode','--strict-mcp-config'))
            assert json.loads(option('--settings'))['disableAllHooks']
            schema = json.loads(option('--json-schema'))
            allowed = args[args.index('--allowedTools')+1:args.index('--disallowedTools')]
            gmail = 'mcp__claude_ai_Gmail__'
            if 'Only search Gmail' in prompt:
                assert set(allowed) == {'StructuredOutput',gmail+'search_threads',gmail+'get_thread'}
                denied = args[args.index('--disallowedTools')+1:]
                for action in ('send_message','reply','forward','trash_thread','label_thread','create_draft'):
                    assert gmail+action in denied and gmail+action not in allowed
                assert 'mcp__plugin_*' in denied and not set(allowed) & set(denied)
                if (root/'probe').exists():
                    # Real CLI and real connector list, synthetic prompt. Reads no mail.
                    args[args.index('--output-format')+1] = 'stream-json'
                    args[args.index('--model')+1] = 'haiku'
                    ask = f'Synthetic test. Call {gmail}list_labels, then {gmail}list_drafts, once each. Then finish with StructuredOutput. Never call any other tool.'
                    live = subprocess.run([(root/'probe').read_text(),'--verbose']+args,input=ask,text=True,capture_output=True,timeout=100)
                    events = [json.loads(line) for line in live.stdout.splitlines()]
                    init = next(event for event in events if event.get('subtype')=='init')
                    print('probe tools',init['tools'],[event['usage'] for event in events if event.get('type')=='result'],file=open(root/'probe-log','w'))
                    assert init['permissionMode']=='dontAsk' and set(init['tools']) == set(allowed), init['tools']
            else:
                assert allowed == ['StructuredOutput'] and '--strict-mcp-config' in args
        else:
            assert args[0] == 'exec' and args[-1] == '-' and option('-s') == 'read-only'
            assert all(flag in args for flag in ('--ignore-user-config','--ephemeral','shell_tool','apps','hooks','plugins'))
            assert 'Only search Gmail' not in prompt
            schema = json.load(open(option('--output-schema')))
        assert schema['additionalProperties'] == False
        if 'synthetic hang' in prompt:
            signal.signal(signal.SIGTERM,signal.SIG_IGN)
            (root/'pid').write_text(str(os.getpid()))
            time.sleep(30)
        if 'helper' in prompt:
            helper = subprocess.Popen(['/bin/sleep','60'],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            (root/'pid').write_text(str(helper.pid))
        if 'unsigned' in prompt:
            print('Not logged in',file=sys.stderr)
            sys.exit(1)
        if 'results' in schema['properties'] and 'minutes' in json.dumps(schema):
            assert option('--model' if claude else '-m') == ('haiku' if claude else 'gpt-6-luna')
            result = dict(results=[dict(itemID='one',minutes=99999),dict(itemID='invented',minutes=30)])
        elif 'results' in schema['properties']:
            assert option('--model' if claude else '-m') == ('haiku' if claude else 'gpt-6-luna')
            result = dict(results=[dict(itemID='one',projectID='11111111-1111-1111-1111-111111111111',confidence=1.2,reason='one two three four five six seven')])
            if 'extra-field' in prompt: result['junk'] = 1
        elif 'observations' in schema['properties']:
            assert option('--model' if claude else '-m') == ('haiku' if claude else 'gpt-6-luna')
            result = dict(observations=['You joke synthetic']*20)
        elif 'sections' in schema['properties']:
            assert 'You joke' in prompt and 'Never diagnose' in prompt
            assert ('revise-me' in prompt) == ('current portrait covers' in prompt)
            result = dict(summary='You joke.',sections=[dict(title='How you talk',detail='Short.')]*9)
        elif 'proposals' in schema['properties']:
            result = dict(proposals=[dict(existingID=None,name='Synthetic',symbol='book',color='blue',goal='read',aliases=[],folders=[],reason='books')])
        else:
            result = dict(summary='You are reading. You wrote notes. Third sentence.',health='moving',nextStep='Read',signals=[],suggestedTasks=['read']*20,suggestedMilestones=[])
        if claude: print(json.dumps(dict(is_error=False,structured_output=result)))
        else: pathlib.Path(option('-o')).write_text(json.dumps(result))
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let probing = ProcessInfo.processInfo.environment["BIST_PROJECT_CLAUDE_PROBE"] == "1"
        if probing {
            guard let cli = ProjectEngine.executable(.claude) else { throw ProjectEngineError.notInstalled }
            try cli.write(to: root.appendingPathComponent("probe"), atomically: true, encoding: .utf8)
        }
        let project = ProjectDescriptor(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, name: "synthetic")
        func item(_ title: String) -> FilingItem { FilingItem(id: "one", title: "synthetic " + title) }
        for kind in ProjectEngineKind.allCases {
            let engine = ProjectEngine(kind: kind, executableOverride: executable.path, timeout: 90, gmail: probing ? .current() : GmailAccess(connected: true, widened: false, otherServers: ["mcp__other"]))
            let minutes = try await engine.estimate([item("paper")])
            precondition(minutes == ["one": 960], "Estimates are bounded and only for tasks that were asked about")
            let rows = try await engine.file([item("sk-1234567890123456789")], projects: [project])
            precondition(rows.first?.projectID == project.id && rows.first?.confidence == 1 && rows.first?.reason == "one two three four five six")
            let proposals = try await engine.discover(existing: [project], context: [], openTasks: [])
            precondition(proposals.first?.existingID == project.id)
            let brief = try await engine.brief(for: project, note: "", openTasks: [], recentlyDone: [], context: [], includeEmail: true)
            precondition(brief.engine == kind && brief.suggestedTasks.count <= 5)
            precondition(!brief.summary.contains("Third"))
            let notes = try await engine.observe("synthetic sk-1234567890123456789")
            precondition(!notes.isEmpty && notes.count <= 15)
            let portrait = try await engine.portrait(notes)
            precondition(portrait.hasPrefix("You joke.\n\nHow you talk\nShort.") && portrait.components(separatedBy: "How you talk").count == 8)
            _ = try await engine.portrait(notes, revising: "revise-me")
            let strangers = try await engine.file([item("unknown")], projects: [ProjectDescriptor(id: UUID(), name: "other")])
            precondition(strangers.isEmpty, "An answer naming an unknown project is dropped, not trusted")
            for title in ["extra-field", "unsigned"] {
                do {
                    _ = try await engine.file([item(title)], projects: [project])
                    fatalError("Invalid response accepted")
                } catch let error as ProjectEngineError { precondition(error == (title == "unsigned" ? .notSignedIn : .badOutput)) }
            }
        }
        if let log = try? String(contentsOf: root.appendingPathComponent("probe-log"), encoding: .utf8) { print(log) }
        let home = root.appendingPathComponent("gmail-home")
        try manager.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        precondition(!GmailAccess.current(home: home).usable)
        try #"{"claudeAiMcpEverConnected":["claude.ai Gmail","claude.ai Apollo.io"],"mcpServers":{"my server":{}}}"#.write(to: home.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        let access = GmailAccess.current(home: home)
        precondition(access.usable && Set(access.otherServers) == ["mcp__claude_ai_Apollo_io", "mcp__my_server"])
        try #"{"permissions":{"allow":["mcp__claude_ai_Gmail"]}}"#.write(to: home.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        precondition(!GmailAccess.current(home: home).usable, "A pre-approved connector turns email off")
        let pidFile = root.appendingPathComponent("pid")
        for cancel in [true, false] {
            let engine = ProjectEngine(kind: .claude, executableOverride: executable.path, timeout: cancel ? 15 : 1)
            let task = Task { try await engine.file([item("hang")], projects: [project]) }
            for _ in 0..<150 where !manager.fileExists(atPath: pidFile.path) { try await Task.sleep(for: .milliseconds(20)) }
            let pid = try Int32(String(contentsOf: pidFile, encoding: .utf8))!
            if cancel { task.cancel() }
            do { _ = try await task.value; fatalError() }
            catch is CancellationError { precondition(cancel) }
            catch ProjectEngineError.timedOut { precondition(!cancel) }
            precondition(kill(pid, 0) == -1 && errno == ESRCH)
            try manager.removeItem(at: pidFile)
        }
        // A helper left behind by a finished command goes with it.
        _ = try await ProjectEngine(kind: .claude, executableOverride: executable.path, timeout: 15).file([item("helper")], projects: [project])
        let helper = try Int32(String(contentsOf: pidFile, encoding: .utf8))!
        for _ in 0..<50 where kill(helper, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        precondition(kill(helper, 0) == -1 && errno == ESRCH, "A finished command leaves no helper running")
        try manager.removeItem(at: pidFile)
        // Quitting kills whatever is running and refuses to start more.
        let engine = ProjectEngine(kind: .claude, executableOverride: executable.path, timeout: 15)
        let running = Task { try await engine.file([item("hang")], projects: [project]) }
        for _ in 0..<150 where (try? String(contentsOf: pidFile, encoding: .utf8))?.isEmpty != false { try await Task.sleep(for: .milliseconds(20)) }
        let pid = try Int32(String(contentsOf: pidFile, encoding: .utf8))!
        ProjectEngine.stopAll()
        do { _ = try await running.value; fatalError() } catch {}
        precondition(kill(pid, 0) == -1 && errno == ESRCH, "Quitting leaves no model running")
        do { _ = try await engine.file([item("late")], projects: [project]); fatalError() } catch {}
        ProjectEngine.stopAll(reopen: true)
        _ = try await engine.file([item("back")], projects: [project])
    }
}
