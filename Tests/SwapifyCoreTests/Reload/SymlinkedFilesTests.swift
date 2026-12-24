import Foundation
import Testing
@testable import SwapifyCore

/// An iOS target that lists a file of the Mac app through a symlink,
/// `iOS/Shared.swift -> ../Mac/Shared.swift`. The build names the file by the symlink.
@Suite struct SymlinkedFilesTests {
    let workspace: Workspace
    var root: String { workspace.root.path }
    var real: String { root + "/Mac/Shared.swift" }

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swapify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Mac"), withIntermediateDirectories: true)
        workspace = Workspace(root: root)
        try "struct Shared {}\n".write(toFile: real, atomically: false, encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(at: workspace.root) }

    /// `<folder>/<name>`, a symlink to the real file, with a relative target as in a repository.
    func link(_ folder: String, _ name: String = "Shared.swift", to target: String = "../Mac/Shared.swift") throws -> String {
        try FileManager.default.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
        let path = root + "/" + folder + "/" + name
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
        return path
    }

    /// A session of `App.app`, whose build compiled each file into a module, with a
    /// compiler that always fails.
    func session(_ compiled: [String: String]) -> Session {
        var session = Session()
        session.build.appPath = root + "/App.app"
        for (file, module) in compiled {
            session.build.commands[file] = ["/usr/bin/false", "-primary-file", file, "-module-name", module]
        }
        return session
    }

    /// The files that a reload of `files` compiles.
    func compiled(_ files: [String], _ session: Session) throws -> [String] {
        try workspace.save(session)
        return try Reloader(workspace: workspace).reload(files: files, snapshot: false).compiled ?? []
    }

    @Test func theSymlinkAndTheRealFileCompileAsTheBuildNamesThem() throws {
        defer { remove() }
        let link = try link("iOS", "SharedView.swift")  // private symbol names depend on the file name
        let session = session([link: "App"])
        #expect(try compiled([link], session) == [link])
        #expect(try compiled([real], session) == [link])
        #expect(try compiled(["iOS/SharedView.swift"], session) == [link])
        #expect(try compiled([link, real], session) == [link])
        #expect(workspace.loadSession().build.changed == [link])
    }

    @Test func aFileOfSeveralFrameworksCompilesForEach() throws {
        defer { remove() }
        let a = try link("KitA"), b = try link("KitB")
        #expect(try compiled([a], session([a: "KitA", b: "KitB"])) == [a, b])
    }

    /// A patch with the widget's module would replace nothing in the app.
    @Test func aFileSharedWithAWidgetCompilesForTheApp() throws {
        defer { remove() }
        let app = try link("iOS"), widget = try link("Widget")
        #expect(try compiled([widget], session([app: "App", widget: "Widget"])) == [app])
        #expect(try compiled([real], session([app: "App", real: "Widget"])) == [app])
        #expect(try compiled([real], session([real: "Kit", widget: "Widget"])) == [real])
    }

    @Test func anEvalRunsInTheModuleOfEitherPath() throws {
        defer { remove() }
        let link = try link("iOS")
        let session = session([link: "App"])
        #expect(try Evaluator.anchor(workspace.sourcePath(link), session: session) == link)
        #expect(try Evaluator.anchor(workspace.sourcePath(real), session: session) == link)
    }

    /// The real file was reloaded as a new file, and then added to the target through a
    /// symlink. Compiled again as a new file, it would declare everything twice.
    @Test func aBuildAdoptsANewFileThatItCompiledThroughASymlink() throws {
        defer { remove() }
        let link = try link("iOS")
        var session = session([:])
        session.build.borrowed = [real: root + "/Mac/App.swift"]
        #expect(session.recordBuild([link: ["swift-frontend", "-primary-file", link]]).isEmpty)
        #expect(session.build.borrowed.isEmpty)
    }

    /// The layout guard compares the edit with the copy, so a copy must not be a symlink
    /// to the edit, and it keeps the name that the build compiled.
    @Test func theCopyOfASymlinkIsTheTextAsBuilt() throws {
        defer { remove() }
        let link = try link("iOS", "SharedView.swift")
        let built = BuiltFiles(workspace: workspace)
        try built.save([link], builtSince: Date())
        try "struct Shared { var edited = true }\n".write(toFile: real, atomically: false, encoding: .utf8)
        #expect(built.copy(of: link).lastPathComponent == "SharedView.swift")
        #expect(try String(contentsOf: built.copy(of: link), encoding: .utf8) == "struct Shared {}\n")
    }

    /// The symlink is older than the build, but its file was written after the build started.
    @Test func aFileWrittenDuringTheBuildGetsNoCopyThroughASymlink() throws {
        defer { remove() }
        let link = try link("iOS", to: real)
        let started = Date()
        try FileManager.default.setAttributes([.modificationDate: started.addingTimeInterval(60)], ofItemAtPath: real)
        let built = BuiltFiles(workspace: workspace)
        try built.save([link], builtSince: started)
        #expect(!built.hasCopy(of: link))
    }

    @Test func theWatchSeesAnEditOfTheRealFile() throws {
        defer { remove() }
        let link = try link("iOS")
        var watcher = Watcher(files: [link], root: root)
        try "struct Shared { var edited = true }\n".write(toFile: real, atomically: false, encoding: .utf8)
        #expect(watcher.changes() == [link])
        #expect(watcher.changes().isEmpty)
    }
}
