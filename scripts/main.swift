import AppKit
import Darwin

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func stopDevelopmentApp(at target: String, identifier: String) {
    let targetPath = URL(fileURLWithPath: target).resolvingSymlinksInPath().path
    let applications = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
        !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == targetPath
    }
    for app in applications where !app.terminate() && !app.isTerminated {
        fail("開発版に終了を要求できませんでした。")
    }
    let deadline = ProcessInfo.processInfo.systemUptime + 15
    while applications.contains(where: { !$0.isTerminated }) {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            fail("開発版の終了を確認できませんでした。アプリに確認画面が表示されている場合は操作してください。")
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    }
}

let args = CommandLine.arguments
guard args.count == 6 else { fail("配置引数が不正です。") }
let action = args[1]
let target = args[2]
let source = args[3]
let identifier = args[4]
let expected = args[5]
if !expected.isEmpty {
    guard Bundle(path: source)?.bundleIdentifier == identifier else { fail("新版の Bundle ID が一致しません。") }
    if action == "dev" { stopDevelopmentApp(at: target, identifier: identifier) }
}
var info = stat()
let exists = lstat(target, &info) == 0
if !exists && errno != ENOENT { fail("配置先を確認できません。") }
let token = exists ? "\(info.st_dev)-\(info.st_ino)-\(info.st_ctimespec.tv_sec)-\(info.st_ctimespec.tv_nsec)" : "new"
let running = action == "install" && !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
let matching = exists && (info.st_mode & S_IFMT) == S_IFDIR && Bundle(path: target)?.bundleIdentifier == identifier
let decision = UpdatePolicy.action(exists: exists, isMatchingBundle: matching, running: running,
                                   expected: expected.isEmpty ? nil : expected, current: token)
guard decision != .refuse else {
    fail(running ? "LURI を終了してから再実行してください。" : "同名の別アプリ、リンク、または配置先の変更を検出しました。")
}
if expected.isEmpty { print(token); exit(0) }
let flag = UInt32(decision == .create ? RENAME_EXCL : RENAME_SWAP)
guard renamex_np(source, target, flag) == 0 else { fail("配置できません。\(String(cString: strerror(errno)))") }
