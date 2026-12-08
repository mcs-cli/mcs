import Foundation
@testable import mcs
import Testing

struct BootstrapUnmatchedSeedKeysTests {
    @Test("Only keys matching neither a prompt nor a placeholder are unmatched")
    func reportsOnlyTypoKeys() {
        let pack = MockPromptTechPack(
            identifier: "seed-pack",
            displayName: "Seed Pack",
            prompts: [PromptDefinition(
                key: "LABEL_PREFIX", type: .input,
                label: nil, defaultValue: nil, options: nil,
                detectPatterns: nil, scriptCommand: nil
            )],
            components: [ComponentDefinition(
                id: "seed-pack.mcp",
                displayName: "MCP Server",
                description: "Test",
                type: .mcpServer,
                packIdentifier: "seed-pack",
                installAction: .mcpServer(MCPServerConfig(
                    name: "test", command: "npx", args: [], env: ["TOKEN": "__API_TOKEN__"]
                ))
            )]
        )
        let file = BootstrapFile(schemaVersion: 1, packs: [
            .init(source: "org/seed-pack", values: [
                "LABEL_PREFIX": "scope:",
                "API_TOKEN": "secret",
                "API_TOKNE": "secret",
            ]),
        ])
        let context = ProjectConfigContext(
            projectPath: FileManager.default.temporaryDirectory,
            repoName: "",
            output: CLIOutput(colorsEnabled: false)
        )

        let unmatched = BootstrapCommand.unmatchedSeedKeys(
            refs: file.packs, packs: [pack], context: context, includeTemplates: true
        )

        #expect(unmatched == ["API_TOKNE"])
    }
}

/// Bootstrap's same-ref short-circuit is what #403 broke: it must not vouch for a checkout
/// that is gone. `perform()` reads the real `~/.mcs`, so the reconcile step is driven directly.
struct BootstrapReconcileMissingCheckoutTests {
    private struct TestSetupError: Error {
        let message: String
    }

    private struct Fixture {
        let tmpDir: URL
        let remoteDir: URL
        let ctx: PackCommandContext
        let taggedSHA: String
        let tipSHA: String
        let entry: PackRegistryFile.PackEntry

        var packPath: URL {
            ctx.env.packsDirectory.appendingPathComponent("boot-pack")
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: tmpDir)
        }
    }

    private func git(_ shell: ShellRunner, _ arguments: [String], context: String) throws -> String {
        let result = shell.run(shell.environment.gitPath, arguments: arguments)
        guard result.succeeded else {
            throw TestSetupError(message: "\(context): \(result.stderr)")
        }
        return result.stdout
    }

    /// A remote with tag `v1` on the first commit and one commit past it, registered at `v1`'s
    /// commit with no checkout on disk.
    private func makeFixture() throws -> Fixture {
        let tmpDir = try makeTmpDir(label: "bootstrap-reconcile")
        let remoteDir = tmpDir.appendingPathComponent("remote.git")
        let workDir = tmpDir.appendingPathComponent("work")
        let env = Environment(home: tmpDir)
        let shell = ShellRunner(environment: env)

        _ = try git(shell, ["init", "--bare", remoteDir.path], context: "git init --bare")
        _ = try git(shell, ["clone", remoteDir.path, workDir.path], context: "git clone")
        for (key, value) in [("user.email", "test@mcs.dev"), ("user.name", "MCS Test"), ("commit.gpgsign", "false")] {
            _ = try git(shell, ["-C", workDir.path, "config", key, value], context: "git config \(key)")
        }

        try """
        schemaVersion: 1
        identifier: boot-pack
        displayName: Boot Pack
        description: A pack with no trustable content
        """.write(to: workDir.appendingPathComponent("techpack.yaml"), atomically: true, encoding: .utf8)
        _ = try git(shell, ["-C", workDir.path, "add", "."], context: "git add")
        _ = try git(shell, ["-C", workDir.path, "commit", "-m", "initial"], context: "git commit")
        _ = try git(shell, ["-C", workDir.path, "tag", "v1"], context: "git tag")
        let taggedSHA = try git(shell, ["-C", workDir.path, "rev-parse", "HEAD"], context: "rev-parse")

        try "next".write(to: workDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        _ = try git(shell, ["-C", workDir.path, "add", "."], context: "git add")
        _ = try git(shell, ["-C", workDir.path, "commit", "-m", "next"], context: "git commit")
        _ = try git(shell, ["-C", workDir.path, "push", "origin", "HEAD", "v1"], context: "git push")
        let tipSHA = try git(shell, ["-C", workDir.path, "rev-parse", "HEAD"], context: "rev-parse")

        let ctx = PackCommandContext(
            env: env,
            output: CLIOutput(colorsEnabled: false),
            shell: shell,
            registry: PackRegistryFile(path: env.packsRegistry)
        )
        let entry = PackRegistryFile.PackEntry(
            identifier: "boot-pack",
            displayName: "Boot Pack",
            author: nil,
            sourceURL: remoteDir.path,
            ref: "v1",
            commitSHA: taggedSHA,
            localPath: "boot-pack",
            addedAt: "2026-09-24T00:00:00Z",
            trustedScriptHashes: [:],
            isLocal: nil
        )
        try ctx.registry.save(PackRegistryFile.RegistryData(packs: [entry]))

        return Fixture(
            tmpDir: tmpDir, remoteDir: remoteDir, ctx: ctx,
            taggedSHA: taggedSHA, tipSHA: tipSHA, entry: entry
        )
    }

    @Test("same-ref entry with a deleted checkout is re-cloned and persisted")
    func sameRefMissingCheckoutReclones() throws {
        let fix = try makeFixture()
        defer { fix.cleanup() }

        let reconciled = try BootstrapCommand.parse([]).reconcileExistingGitPack(
            existing: fix.entry,
            pack: BootstrapFile.PackRef(source: fix.remoteDir.path, ref: "v1"),
            ctx: fix.ctx
        )

        #expect(reconciled.commitSHA == fix.taggedSHA)
        #expect(!PackRegistryFile.PackEntry.isCheckoutMissing(at: fix.packPath))
        let persisted = try fix.ctx.loadRegistry().packs
        #expect(persisted.count == 1)
        #expect(persisted.first?.ref == "v1")
    }

    @Test("changed ref with a deleted checkout is re-cloned at the declared ref")
    func changedRefMissingCheckoutReclonesAtDeclaredRef() throws {
        let fix = try makeFixture()
        defer { fix.cleanup() }

        let reconciled = try BootstrapCommand.parse([]).reconcileExistingGitPack(
            existing: fix.entry,
            pack: BootstrapFile.PackRef(source: fix.remoteDir.path, ref: nil),
            ctx: fix.ctx
        )

        #expect(reconciled.commitSHA == fix.tipSHA)
        #expect(reconciled.ref == nil)
        let persisted = try fix.ctx.loadRegistry().packs
        #expect(persisted.first?.commitSHA == fix.tipSHA)
        #expect(persisted.first?.ref == nil)
    }

    @Test("An mcs.yaml ref pinned to a commit SHA moves the checkout there, then stays put")
    func commitSHARefPinsCheckout() throws {
        let fix = try makeFixture()
        defer { fix.cleanup() }
        let command = try BootstrapCommand.parse([])
        let source = fix.remoteDir.path

        let atTip = try command.reconcileExistingGitPack(
            existing: fix.entry, pack: BootstrapFile.PackRef(source: source, ref: nil), ctx: fix.ctx
        )
        #expect(atTip.commitSHA == fix.tipSHA)

        let pinned = try command.reconcileExistingGitPack(
            existing: atTip, pack: BootstrapFile.PackRef(source: source, ref: fix.taggedSHA), ctx: fix.ctx
        )
        #expect(pinned.commitSHA == fix.taggedSHA)
        #expect(BootstrapCommand.PackStatus(existing: atTip, reconciled: pinned) == .moved(to: fix.taggedSHA))
        let persisted = try fix.ctx.loadRegistry().packs.first
        #expect(persisted?.ref == fix.taggedSHA)
        #expect(persisted?.commitSHA == fix.taggedSHA)

        let again = try command.reconcileExistingGitPack(
            existing: pinned, pack: BootstrapFile.PackRef(source: source, ref: fix.taggedSHA), ctx: fix.ctx
        )
        #expect(BootstrapCommand.PackStatus(existing: pinned, reconciled: again) == .unchanged)
    }

    @Test("A pack first added from mcs.yaml at a commit SHA is checked out at that commit")
    func commitSHARefOnFirstAdd() throws {
        let fix = try makeFixture()
        defer { fix.cleanup() }
        try fix.ctx.registry.save(PackRegistryFile.RegistryData(packs: []))

        let outcome = try PackAdder(ctx: fix.ctx).add(
            source: .gitURL(fix.remoteDir.path),
            ref: fix.taggedSHA,
            options: PackAdder.Options(duplicatePolicy: .autoAccept, showNextSteps: false, trustPolicy: .autoAccept)
        )

        guard case let .installed(entry) = outcome else {
            Issue.record("expected the pack to be installed, got \(outcome)")
            return
        }
        #expect(entry.commitSHA == fix.taggedSHA)
        #expect(entry.ref == fix.taggedSHA)
    }
}

struct BootstrapFileIdentityTests {
    @Test("Every clone style of one repo yields the same owner identity", arguments: [
        "git@github.com:Org/Config.git",
        "https://github.com/Org/Config.git",
        "https://user:token@GitHub.com/Org/Config",
        "ssh://git@github.com/Org/Config.git/",
    ])
    func normalizedRemote(raw: String) {
        #expect(BootstrapCommand.normalizedRemote(raw) == "github.com/Org/Config")
    }

    @Test("A file outside a git repo is identified by its canonical path")
    func pathIdentityOutsideRepo() throws {
        let dir = try makeTmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(BootstrapFile.defaultFilename)

        let identity = BootstrapCommand.fileIdentity(of: file, shell: ShellRunner(environment: Environment(home: dir)))

        #expect(identity == file.resolvingSymlinksInPath().path)
    }
}

struct BootstrapFileLocationTests {
    private let cwd = URL(fileURLWithPath: "/tmp/mcs-project")

    @Test("Without --file the bootstrap file is mcs.yaml in the cwd")
    func defaultsToCwd() {
        #expect(BootstrapCommand.bootstrapFileURL(option: nil, cwd: cwd).path == "/tmp/mcs-project/mcs.yaml")
    }

    @Test("A relative --file path resolves against the cwd")
    func relativeFile() {
        let url = BootstrapCommand.bootstrapFileURL(option: "../config/team.yaml", cwd: cwd)
        #expect(url.path == "/tmp/config/team.yaml")
    }

    @Test("A --file folder reads the mcs.yaml inside it")
    func directoryAppendsDefaultFilename() throws {
        let dir = try makeTmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = BootstrapCommand.bootstrapFileURL(option: dir.path, cwd: cwd)
        #expect(url.path == dir.standardizedFileURL.appendingPathComponent(BootstrapFile.defaultFilename).path)
    }

    @Test("A --file with a custom name is used as-is")
    func customFileName() throws {
        let dir = try makeTmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("team.yaml")
        try "schemaVersion: 1\n".write(to: file, atomically: true, encoding: .utf8)

        let url = BootstrapCommand.bootstrapFileURL(option: file.path, cwd: cwd)
        #expect(url.path == file.standardizedFileURL.path)
    }

    @Test("Remedy hints re-run with the same --file, quoted for the shell")
    func rerunCommandKeepsFile() throws {
        #expect(try BootstrapCommand.parse([]).bootstrapCommand == "mcs bootstrap")
        let command = try BootstrapCommand.parse(["--file", "/tmp/org config/team.yaml"])
        #expect(command.bootstrapCommand == "mcs bootstrap --file '/tmp/org config/team.yaml'")
    }

    @Test("A relative local source resolves against the file's folder, not the cwd")
    func installPacksResolvesAgainstFileFolder() throws {
        let tmpDir = try makeTmpDir()
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let home = tmpDir.appendingPathComponent("home")
        let configDir = tmpDir.appendingPathComponent("config")
        let packDir = configDir.appendingPathComponent("packs/demo")
        try FileManager.default.createDirectory(at: packDir, withIntermediateDirectories: true)
        try """
        schemaVersion: 1
        identifier: demo-pack
        displayName: Demo Pack
        description: A local pack beside the bootstrap file
        """.write(to: packDir.appendingPathComponent("techpack.yaml"), atomically: true, encoding: .utf8)
        let env = Environment(home: home)
        let ctx = PackCommandContext(
            env: env,
            output: CLIOutput(colorsEnabled: false),
            shell: ShellRunner(environment: env),
            registry: PackRegistryFile(path: env.packsRegistry)
        )
        let file = BootstrapFile(schemaVersion: 1, packs: [BootstrapFile.PackRef(source: "./packs/demo")])

        let declared = try BootstrapCommand.parse([]).installPacks(
            file: file,
            filePath: configDir.appendingPathComponent("team.yaml"),
            ctx: ctx
        )

        #expect(declared.map(\.identifier) == ["demo-pack"])
        #expect(try ctx.loadRegistry().packs.map(\.sourceURL) == [packDir.path])
    }
}
