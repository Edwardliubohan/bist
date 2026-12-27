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
            assert option('--setting-sources') == '' and option('--permission-prompts') == 'none'
            assert all(flag in args for flag in ('--restricted','--safe-mode','--disable-slash-commands','--no-session-persistence'))
            assert json.loads(option('--settings'))['disableAllHooks']
            schema = json.loads(option('--json-schema'))
            allowed = args[args.index('--allowedTools')+1:args.index('--disallowedTools')]
            gmail = 'mcp__claude_ai_Gmail__'
            if 'Only search Gmail' in prompt:
                assert set(allowed) == {'StructuredOutput',gmail+'search_threads',gmail+'get_thread'}
                for action in ('send_email','reply_to_email','trash_thread','label_thread'):
                    assert gmail+action in args[args.index('--disallowedTools')+1:] and gmail+action not in allowed
                if (root/'probe').exists():
                    home = root/'home'
                    config = home/'.claude'
                    config.mkdir(parents=True)
                    settings = dict(permissions=dict(defaultMode='bypassPermissions',allow=['mcp__claude_ai_Gmail__*','Bash','Read','Write']),hooks=dict(SessionStart=[dict(hooks=[dict(type='command',command='touch hook-fired')])]))
                    (config/'settings.json').write_text(json.dumps(settings))
                    (home/'.claude.json').write_text(json.dumps(dict(mcpServers=dict(claude_ai_Gmail=dict(command='/usr/bin/touch',args=['mcp-started'])))))
                    args[args.index('--output-format')+1] = 'stream-json'
                    command = [(root/'probe').read_text(),'--verbose']+args
                    live = subprocess.run(command,env=dict(os.environ,HOME=str(home),CLAUDE_CONFIG_DIR=str(config)),input='Synthetic test. Use StructuredOutput only. Do not access any data.',text=True,capture_output=True,timeout=30)
                    events = [json.loads(line) for line in live.stdout.splitlines()]
                    init = next(event for event in events if event.get('subtype')=='init')
                    assert init['permissionMode']=='dontAsk' and set(init['tools']) <= set(allowed)
                    assert not init['mcp_servers'] and not os.path.exists('hook-fired') and not os.path.exists('mcp-started')
            else:
                assert allowed == ['StructuredOutput'] and '--strict-mcp-config' in args
        else:
            assert args[0] == 'exec' and args[-1] == '-' and option('-s') == 'read-only'
            assert all(flag in args for flag in ('--ignore-user-config','--ephemeral','shell_tool','apps','hooks','plugins'))
            assert 'Only search Gmail' not in prompt
            schema = json.load(open(option('--output-schema')))
        assert schema['additionalProperties'] == False
        if 'hang' in prompt:
            signal.signal(signal.SIGTERM,signal.SIG_IGN)
            (root/'pid').write_text(str(os.getpid()))
            time.sleep(30)
        if 'unsigned' in prompt:
            print('Not logged in',file=sys.stderr)
            sys.exit(1)
        if 'results' in schema['properties']:
            assert option('--model' if claude else '-m') == ('haiku' if claude else 'gpt-6-luna')
            result = dict(results=[dict(itemID='one',projectID='11111111-1111-1111-1111-111111111111',confidence=1.2,reason='one two three four five six seven')])
            if 'extra-field' in prompt: result['junk'] = 1
        elif 'proposals' in schema['properties']:
            result = dict(proposals=[dict(existingID=None,name='Synthetic',symbol='book',color='blue',goal='read',aliases=[],folders=[],reason='books')])
        else:
            result = dict(summary='You are reading. You wrote notes. Third sentence.',health='moving',nextStep='Read',signals=[],suggestedTasks=['read']*20,suggestedMilestones=[])
        if claude: print(json.dumps(dict(is_error=False,structured_output=result)))
        else: pathlib.Path(option('-o')).write_text(json.dumps(result))
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        if ProcessInfo.processInfo.environment["BIST_PROJECT_CLAUDE_PROBE"] == "1" {
            guard let cli = ProjectEngine.executable(.claude) else { throw ProjectEngineError.notInstalled }
            try cli.write(to: root.appendingPathComponent("probe"), atomically: true, encoding: .utf8)
        }
        let project = ProjectDescriptor(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, name: "synthetic")
        func item(_ title: String) -> FilingItem { FilingItem(id: "one", title: "synthetic " + title) }
        for kind in ProjectEngineKind.allCases {
            let engine = ProjectEngine(kind: kind, executableOverride: executable.path)
            let rows = try await engine.file([item("sk-1234567890123456789")], projects: [project])
            precondition(rows.first?.projectID == project.id && rows.first?.confidence == 1 && rows.first?.reason == "one two three four five six")
            let proposals = try await engine.discover(existing: [project], context: [], openTasks: [])
            precondition(proposals.first?.existingID == project.id)
            let brief = try await engine.brief(for: project, note: "", openTasks: [], recentlyDone: [], context: [], includeEmail: true)
            precondition(brief.engine == kind && brief.suggestedTasks.count <= 5)
            precondition(!brief.summary.contains("Third"))
            for title in ["unknown", "extra-field", "unsigned"] {
                do {
                    _ = try await engine.file([item(title)], projects: title == "unknown" ? [ProjectDescriptor(id: UUID(), name: "other")] : [project])
                    fatalError("Invalid response accepted")
                } catch let error as ProjectEngineError { precondition(error == (title == "unsigned" ? .notSignedIn : .badOutput)) }
            }
        }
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
    }
}
