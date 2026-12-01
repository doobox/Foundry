import Foundation
import Testing
@testable import Foundry

struct PHPPreviewRuntimeTests {
    @Test
    func missingBundledRuntimeReportsItsExpectedLocation() throws {
        let bundleURL = URL(fileURLWithPath: "/tmp/FoundryMissingRuntime.app", isDirectory: true)
        let support = try emptySupportDirectory()
        defer { try? FileManager.default.removeItem(at: support) }

        do {
            _ = try PHPPreviewRuntime.bundled(bundleURL: bundleURL, environment: [:], supportURL: support)
            Issue.record("Expected the missing runtime to throw.")
        } catch let PHPPreviewRuntimeError.unavailable(url) {
            #expect(url.path.hasSuffix("Contents/Resources/php-cgi"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func environmentOverrideWins() throws {
        let directory = try emptySupportDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundleURL = try fakeBundle(in: directory)
        let support = directory.appending(path: "Support", directoryHint: .isDirectory)
        _ = try executable(named: "php-cgi", in: support)
        let override = try executable(named: "other-php-cgi", in: directory)

        let runtime = try PHPPreviewRuntime.bundled(
            bundleURL: bundleURL,
            environment: ["FOUNDRY_PHP_CGI": override.path],
            supportURL: support
        )

        #expect(runtime.executableURL == override)
    }

    @Test
    func supportFolderRuntimeReplacesTheBundledOne() throws {
        let directory = try emptySupportDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundleURL = try fakeBundle(in: directory)
        let support = directory.appending(path: "Support", directoryHint: .isDirectory)
        let override = try executable(named: "php-cgi", in: support)

        let runtime = try PHPPreviewRuntime.bundled(bundleURL: bundleURL, environment: [:], supportURL: support)

        #expect(runtime.executableURL == override)
    }

    @Test
    func aSupportFolderFileThatCannotRunIsIgnored() throws {
        let directory = try emptySupportDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundleURL = try fakeBundle(in: directory)
        let support = directory.appending(path: "Support", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("not a runtime".utf8).write(to: support.appending(path: "php-cgi"))

        let runtime = try PHPPreviewRuntime.bundled(bundleURL: bundleURL, environment: [:], supportURL: support)

        #expect(runtime.executableURL.path.hasPrefix(bundleURL.path))
    }

    @Test
    func anUnusableEnvironmentOverrideIsReported() throws {
        let directory = try emptySupportDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundleURL = try fakeBundle(in: directory)

        do {
            _ = try PHPPreviewRuntime.bundled(
                bundleURL: bundleURL,
                environment: ["FOUNDRY_PHP_CGI": "/nowhere/php-cgi"],
                supportURL: directory
            )
            Issue.record("Expected an explicit but unusable override to throw.")
        } catch let PHPPreviewRuntimeError.invalidOverride(url) {
            #expect(url.path == "/nowhere/php-cgi")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    private func emptySupportDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "FoundryPHPTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fakeBundle(in directory: URL) throws -> URL {
        let bundleURL = directory.appending(path: "Foundry.app", directoryHint: .isDirectory)
        _ = try executable(named: "Contents/Resources/php-cgi", in: bundleURL)
        return bundleURL
    }

    @discardableResult
    private func executable(named name: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test
    func executesAndParsesCGIResponse() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "FoundryPHPTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let executableURL = directory.appending(path: "fake-php-cgi")
        let scriptURL = directory.appending(path: "index.php")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = """
        #!/bin/sh
        printf 'Status: 201 Created\r\nContent-Type: text/html; charset=utf-8\r\nX-Query: %s\r\n\r\n' "$QUERY_STRING"
        printf 'Rendered:'
        cat
        """
        try Data(executable.utf8).write(to: executableURL)
        try Data("<?php echo 'unused'; ?>".utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

        let response = try await PHPPreviewRuntime(executableURL: executableURL).execute(
            scriptURL: scriptURL,
            request: .init(
                method: "POST",
                scriptName: "/index.php",
                query: "name=Foundry",
                body: Data("Hello".utf8),
                contentType: "text/plain"
            )
        )

        #expect(response.statusCode == 201)
        #expect(response.headers["Content-Type"] == "text/html; charset=utf-8")
        #expect(response.headers["X-Query"] == "name=Foundry")
        #expect(String(data: response.body, encoding: .utf8) == "Rendered:Hello")
    }
}
