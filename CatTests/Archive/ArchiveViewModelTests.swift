import Foundation
import Combine
import Testing
@testable import Cat

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ArchiveViewModelTests {
    @Test(arguments: [ArchiveCompressionFormat.zip, .sevenZip, .dmg])
    func passwordFieldsMustBeEmptyOrMatch(format: ArchiveCompressionFormat) {
        var form = ArchiveFormState()
        form.format = format
        form.volumeName = "Test"
        #expect(form.canCompress && !form.encrypted)
        form.confirmation = "example"
        #expect(!form.canCompress && form.passwordError != nil)
        form.password = "other"
        #expect(!form.canCompress)
        form.password = form.confirmation
        #expect(form.canCompress && form.encrypted)
        form.confirmation = ""
        #expect(!form.canCompress)
        form.clearPassword()
        #expect(form.canCompress && !form.encrypted)
    }

    @Test func passwordValidationUsesTheBytesSentToTheArchiveTool() throws {
        var form = ArchiveFormState()
        form.format = .sevenZip
        form.password = "café"
        form.confirmation = "cafe\u{301}"
        #expect(!form.canCompress && !form.canSubmitPassword(for: .encryptedSevenZip))
        #expect(form.passwordError != nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).7z")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let request = ArchiveRequest(operation: .encryptedSevenZip, urls: [file])
        for password in ["a\r\nb", "a\rb", "a\nb", "a\0b", String(repeating: "é", count: 513)] {
            form.password = password
            form.confirmation = password
            #expect(!form.canCompress && !form.canSubmitPassword(for: .extract))
            #expect(throws: ArchiveError.invalidPassword) { try ArchiveService.validate(request, password: password) }
            #expect(throws: ArchiveError.invalidPassword) { try ArchiveReader.validate(file, password: password) }
        }
    }

    @Test func diskImageAndArchiveLevelsRemainIndependent() {
        var form = ArchiveFormState()
        form.format = .zip
        form.level = .store
        form.format = .dmg
        #expect(form.diskImageFormat == .lzfse && form.level == .normal)
        form.diskImageFormat = .zlib
        form.level = .maximum
        form.diskImageFormat = .readOnly
        #expect(form.level == .store)
        form.format = .zip
        #expect(form.level == .store)
        form.level = .fast
        form.format = .dmg
        form.diskImageFormat = .zlib
        #expect(form.level == .maximum)
        form.diskImageFormat = .readOnly
        form.format = .zip
        #expect(form.level == .fast)
    }

    @Test func configuredBatchPinsEverySourceBeforeTheConfirmation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["one", "two"].map { root.appendingPathComponent($0) }
        for file in files { try Data("first".utf8).write(to: file) }
        let model = ArchiveViewModel(requests: [.init(operation: .compress, urls: files)])
        let prepared = await model.prepareDeletion(for: 0, separately: true)
        try #require(prepared)
        try Data("other".utf8).write(to: files[1], options: .atomic)
        model.submitCompression(for: 0, format: .zip, level: .normal, password: nil, deletesSourcesAfterSuccess: true, separately: true)
        try await waitUntilIdle(model)
        #expect(model.rows[0].output != nil)
        #expect(model.rows[1].error == ArchiveSourceSnapshot.Failure.changed.localizedDescription)
        #expect(try String(contentsOf: files[1], encoding: .utf8) == "other")
    }

    @Test func storeOnlyIsCustomCompressionLevel() throws {
        #expect(ArchiveCompressionLevel.allCases.first == .store)
        #expect(!ArchiveCompressionLevel.defaultCases.contains(.store))
        let defaults = try AppPreferences(container: SharedDataManager.makeInMemoryContainer())
        #expect(ArchiveCompressionLevel.loadDefault(from: defaults) == .normal)
        defaults.set(ArchiveCompressionLevel.fast.rawValue, forKey: "archiveCompressionLevel")
        #expect(ArchiveCompressionLevel.loadDefault(from: defaults) == .fast)
        defaults.set(ArchiveCompressionLevel.store.rawValue, forKey: "archiveCompressionLevel")
        #expect(ArchiveCompressionLevel.loadDefault(from: defaults) == .normal)
        var form = ArchiveFormState()
        form.level = .store
        #expect(form.level == .store)
    }

    @Test func separateCompressionPreservesAllOptionsAndDeletesOnlyVerifiedSources() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-separate-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["first.txt", "second.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let model = ArchiveViewModel(requests: [.init(operation: .compress, urls: sources)])
        model.submitCompression(for: 0, format: .sevenZip, level: .fast, password: "password",
                                solid: false, verifyAfterCompression: true, excludeMacResourceFiles: true,
                                deletesSourcesAfterSuccess: true, separately: true, encryptFileNames: false)
        try await waitUntilIdle(model)
        #expect(model.rows.count == 2)
        #expect(model.shouldCloseAutomatically)
        for row in model.rows {
            #expect(row.request.urls.count == 1)
            #expect(row.request.solid == false)
            #expect(row.request.encryptFileNames == false)
            #expect(row.request.excludeMacResourceFiles == true)
            #expect(!FileManager.default.fileExists(atPath: row.request.urls[0].path))
            let archive = try #require(row.output)
            let extracted = try await ArchiveService.perform(.init(operation: .extract, urls: [archive]), password: "password")
            #expect(try String(contentsOf: extracted.appendingPathComponent(row.request.urls[0].lastPathComponent), encoding: .utf8)
                    == row.request.urls[0].lastPathComponent)
        }
    }

    @Test func progressDoesNotInvalidateBatchAndPendingPromptTracksCancellation() {
        let model = ArchiveViewModel(requests: (0..<1000).map { _ in
            ArchiveRequest(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/file")])
        })
        #expect(model.pendingRow?.id == 0)
        var batchChanges = 0
        var progressChanges = 0
        let batch = model.objectWillChange.sink { batchChanges += 1 }
        let progress = model.activity.objectWillChange.sink { progressChanges += 1 }
        for _ in 0..<20 { model.activity.update(.init(fraction: 0.25)) }
        #expect(batchChanges == 0)
        #expect(progressChanges == 1)
        model.cancel()
        #expect(model.pendingRow == nil)
        #expect(model.rows.allSatisfy { !$0.needsConfiguration && $0.error != nil })
        withExtendedLifetime((batch, progress)) {}
    }

    @Test func archiveWindowUsesCompactConfigurationAndProgressHeights() {
        let model = ArchiveViewModel(requests: [
            ArchiveRequest(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/file")])
        ])
        #expect(model.preferredWindowHeight == 500)
        #expect(ArchiveViewModel.windowHeight(rows: model.rows, isRunning: true) == 80)
    }

    @Test(arguments: [false, true])
    func successfulAutoCloseKeepsTheCompactProgressHeight(verify: Bool) {
        let request = ArchiveRequest(operation: .zip, urls: [URL(fileURLWithPath: "/tmp/file")],
                                     verifyAfterCompression: verify)
        let rows = [ArchiveViewModel.Row(
            id: 0,
            request: request,
            output: URL(fileURLWithPath: "/tmp/file.zip")
        )]

        #expect(ArchiveViewModel.shouldCloseAutomatically(rows: rows, isRunning: false))
        #expect(ArchiveViewModel.windowHeight(rows: rows, isRunning: false) == 80)
    }

    @Test func submittingCompressionSkipsTheIntermediateIdleLayout() {
        let model = ArchiveViewModel(requests: [
            ArchiveRequest(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/file")])
        ])
        var observedHeights: [CGFloat] = []
        let changes = model.$rows.combineLatest(model.$isRunning).dropFirst().sink { rows, isRunning in
            observedHeights.append(ArchiveViewModel.windowHeight(rows: rows, isRunning: isRunning))
        }

        model.submitCompression(for: 0, format: .zip, level: .normal, password: nil)

        #expect(model.isRunning)
        #expect(!observedHeights.isEmpty)
        #expect(observedHeights.allSatisfy { $0 == 80 })
        model.cancel()
        withExtendedLifetime(changes) {}
    }

    @Test func failedVerificationKeepsTheResultWindowOpen() {
        let rows = [ArchiveViewModel.Row(
            id: 0,
            request: ArchiveRequest(operation: .zip, urls: [URL(fileURLWithPath: "/tmp/file")],
                                    verifyAfterCompression: true),
            error: ArchiveError.verificationFailed("Damaged archive").localizedDescription
        )]
        #expect(!ArchiveViewModel.shouldCloseAutomatically(rows: rows, isRunning: false))
        #expect(ArchiveViewModel.windowHeight(rows: rows, isRunning: false) == 340)
    }

    @Test func activityCombinesBatchAndVerificationProgress() {
        let activity = ArchiveViewModel.Activity()
        activity.update(.init(fraction: 0.5), completedCount: 1, totalCount: 2)
        #expect(activity.state.overallFraction == 0.75)
        activity.update(.init(fraction: 1), completedCount: 0, totalCount: 1, includesVerification: true)
        #expect(activity.state.overallFraction == 0.9)
        activity.update(.init(fraction: 0.5, isVerifying: true), includesVerification: true)
        #expect(abs((activity.state.overallFraction ?? 0) - 0.95) < 0.0001)
        #expect(activity.isVerifying)
    }

    @Test func activityAggregatesConcurrentJobsWithoutCountingUnknownWorkAsFinished() {
        let activity = ArchiveViewModel.Activity()
        activity.update([.init(fraction: 0.5), .init(fraction: 0.25)], completedCount: 1, totalCount: 4)
        #expect(activity.state.overallFraction == 0.4375)
        activity.update([.init(), .init(fraction: 0.5)], completedCount: 1, totalCount: 4)
        #expect(activity.state.overallFraction == 0.375)
        activity.update([], completedCount: 4, totalCount: 4)
        #expect(activity.state.overallFraction == 1)
    }

    @Test(arguments: [ArchiveOperation.extract, .autoExtract])
    func extractionRunsTwoJobsAndRefillsOnlyTheFreedSlot(operation: ArchiveOperation) async throws {
        let gate = ArchiveBatchGate()
        let requests = (0..<4).map { ArchiveRequest(operation: operation, urls: [URL(fileURLWithPath: "/tmp/batch-\($0).zip")]) }
        let model = ArchiveViewModel(requests: requests, performArchive: { request, _, _, _ in
            try await gate.perform(request)
        })
        defer { model.cancel() }
        model.start()
        try await gate.waitForStartedCount(2)
        #expect(await gate.started.count == 2)
        #expect(model.rows.filter(\.isRunning).count == 2)
        await gate.complete(requests[0].urls[0])
        try await gate.waitForStartedCount(3)
        #expect(await gate.started.count == 3)
        #expect(model.rows.filter(\.isRunning).count == 2)
        await gate.complete(requests[1].urls[0])
        try await gate.waitForStartedCount(4)
        await gate.complete(requests[2].urls[0])
        await gate.complete(requests[3].urls[0])
        try await waitUntilIdle(model)
        #expect(model.shouldCloseAutomatically)
        #expect(model.activity.state.overallFraction == 1)
    }

    @Test func cancellingBatchStopsBothActiveJobsAndLeavesQueuedJobsUnstarted() async throws {
        let gate = ArchiveBatchGate()
        let model = ArchiveViewModel(requests: (0..<4).map {
            ArchiveRequest(operation: .extract, urls: [URL(fileURLWithPath: "/tmp/cancel-\($0).zip")])
        }, performArchive: { request, _, _, _ in try await gate.perform(request) })
        defer { model.cancel() }
        model.start()
        try await gate.waitForStartedCount(2)
        model.cancel()
        try await waitUntilIdle(model)
        #expect(await gate.started.count == 2)
        #expect(await gate.pendingCount == 0)
        #expect(model.rows.allSatisfy { !$0.isRunning && $0.output == nil && $0.error == AppLocalization.localized("Cancelled") })
    }

    @Test(arguments: [ArchiveOperation.zip, .extractAndDelete, .extract])
    func compressionAndDeletionBatchesKeepTheirSequentialOrder(operation: ArchiveOperation) async throws {
        let gate = ArchiveBatchGate()
        let requests = (0..<3).map {
            ArchiveRequest(operation: operation, urls: [URL(fileURLWithPath: "/tmp/ordered-\($0).zip")],
                           deletesSourcesAfterSuccess: operation == .extract)
        }
        let model = ArchiveViewModel(requests: requests, performArchive: { request, _, _, _ in try await gate.perform(request) })
        defer { model.cancel() }
        model.start()
        for count in 1...3 {
            try await gate.waitForStartedCount(count)
            #expect(await gate.started == requests.prefix(count).map { $0.urls[0] })
            #expect(model.rows.filter(\.isRunning).count == 1)
            await gate.complete(requests[count - 1].urls[0])
        }
        try await waitUntilIdle(model)
        #expect(model.shouldCloseAutomatically)
    }

    @Test func completedArchiveCanBeObservedAfterTheWorkerReturns() async throws {
        let url = URL(fileURLWithPath: "/tmp/already-finished.zip")
        let model = ArchiveViewModel(requests: [.init(operation: .extract, urls: [url])],
                                     performArchive: { _, _, _, _ in url })
        model.start()
        try await waitUntilIdle(model)
        // Observers that subscribe after completion must see the current state too.
        try await waitUntilIdle(model)
        #expect(model.rows.first?.output == url)
    }

    @Test(arguments: [ArchiveCompressionFormat.zip, .sevenZip])
    func volumePresetsAndCustomSizeValidation(format: ArchiveCompressionFormat) {
        var form = ArchiveFormState()
        form.format = format
        #expect(form.solid)
        #expect(!form.verifyAfterCompression)
        #expect(form.volumeSize == nil)
        #expect(form.canCompress)
        let expected: [UInt64] = [5_000_000, 100_000_000, 734_003_200, 4_700_000_000, 4_293_918_720]
        #expect(ArchiveFormState.volumeSizePresets.count == expected.count)
        for (preset, bytes) in zip(ArchiveFormState.volumeSizePresets, expected) {
            form.volumeSizeText = preset
            #expect(form.volumeSize == bytes)
            #expect(form.canCompress)
        }
        form.volumeSizeText = " 25 mib "
        #expect(form.volumeSize == 26_214_400)
        #expect(form.canCompress)
        for bytes in [UInt64(1), 9_007_199_254_740_993, UInt64(Int64.max)] {
            form.volumeSizeText = String(bytes)
            #expect(form.volumeSize == bytes)
        }
        for invalid in ["0", "-1", "+1", "1.5", "NaN", "1m", "9223372036854775808", "999999999999999999999"] {
            form.volumeSizeText = invalid
            #expect(form.volumeSize == nil)
            #expect(form.volumeSizeError != nil)
            #expect(!form.canCompress)
        }
        form.volumeSizeText = "  "
        #expect(form.volumeSize == nil)
        #expect(form.canCompress)
    }

    @Test(arguments: [ArchiveCompressionFormat.tarGzip, .dmg, .sevenZip])
    func disabledVolumeInputIsIgnored(format: ArchiveCompressionFormat) {
        var form = ArchiveFormState()
        form.format = format
        form.volumeName = "Test"
        form.windowsSelfExtracting = format == .sevenZip
        form.volumeSizeText = "5 MB"
        #expect(form.volumeSize == nil)
        form.volumeSizeText = "invalid"
        #expect(form.volumeSizeError == nil)
        #expect(form.canCompress)
    }

    @Test func customVolumeAndSolidOptionsReachWorker() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-volume-view-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("file.txt")
        let contents = Data((0..<8_192).map { _ in UInt8.random(in: .min ... .max) })
        try contents.write(to: source)
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: .compress, urls: [source])])
        model.start()
        model.submitCompression(for: 0, format: .tarGzip, level: .fast, password: nil, volumeSize: 1_024)
        #expect(model.rows[0].needsConfiguration)
        #expect(!model.isRunning)
        #expect(model.rows[0].error == ArchiveError.splittingNotSupported.localizedDescription)
        model.submitCompression(for: 0, format: .sevenZip, level: .fast, password: nil, volumeSize: 1_024, solid: false)
        try await waitUntilIdle(model)
        #expect(model.rows[0].request.volumeSize == 1_024)
        #expect(model.rows[0].request.solid == false)
        let archive = try #require(model.rows[0].output)
        #expect(archive.lastPathComponent.hasSuffix(".7z.001"))
        let output = try await ArchiveService.perform(ArchiveRequest(operation: .extract, urls: [archive]))
        #expect(try Data(contentsOf: output.appendingPathComponent("file.txt")) == contents)
    }

    @Test(arguments: [ArchiveOperation.compress, .zip, .sevenZip, .tarGzip, .encryptedZip, .encryptedSevenZip])
    func compressionSettingsReachEveryEntryPoint(operation: ArchiveOperation) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-settings-view-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: source.appendingPathComponent("keep.txt"))
        try Data("skip".utf8).write(to: source.appendingPathComponent(".DS_Store"))
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: operation, urls: [source])],
                                     compressionSettings: ArchiveCompressionSettings(excludeFiles: true, threadCount: 1))
        model.start()
        let password = operation.isEncryptedCompression ? "test-password" : nil
        if operation == .compress {
            model.submitCompression(for: 0, format: .zip, level: .fast, password: nil)
        } else if let password {
            model.submitPassword(for: 0, password: password)
        }
        try await waitUntilIdle(model)
        let archive = try #require(model.rows[0].output)
        #expect(model.shouldCloseAutomatically)
        let output = try await ArchiveService.perform(ArchiveRequest(operation: .extract, urls: [archive]), password: password)
        #expect(try String(contentsOf: output.appendingPathComponent("project/keep.txt"), encoding: .utf8) == "keep")
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("project/.DS_Store").path))
    }

    @Test(arguments: ArchiveCompressionFormat.archiveFormats, [false, true])
    func configurableCompressionWaitsForSubmission(format: ArchiveCompressionFormat, encrypted: Bool) async throws {
        if format == .tarGzip && encrypted { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-options-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file.txt")
        try Data("configurable contents".utf8).write(to: file)
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: .compress, urls: [file])])
        model.start()
        #expect(model.rows[0].needsConfiguration)
        #expect(!model.isRunning)
        #expect(!model.shouldCloseAutomatically)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["file.txt"])

        var observedHeights: [CGFloat] = []
        let changes = model.$rows.combineLatest(model.$isRunning).dropFirst().sink { rows, isRunning in
            observedHeights.append(ArchiveViewModel.windowHeight(rows: rows, isRunning: isRunning))
        }
        let password = encrypted ? "test-password" : nil
        model.submitCompression(for: 0, format: format, level: .fast, password: password, verifyAfterCompression: true)
        try await waitUntilIdle(model)
        let archive = try #require(model.rows[0].output)
        #expect(!model.rows[0].needsConfiguration)
        #expect(model.rows[0].request.compressionLevel == .fast)
        #expect(model.rows[0].request.verifyAfterCompression)
        #expect(model.rows[0].error == nil)
        #expect(!model.isVerifying)
        #expect(model.shouldCloseAutomatically)
        #expect(model.preferredWindowHeight == 80)
        #expect(!observedHeights.isEmpty)
        #expect(observedHeights.allSatisfy { $0 == 80 })
        withExtendedLifetime(changes) {}
        if encrypted {
            await #expect(throws: ArchiveError.passwordRequired) {
                try await ArchiveService.perform(ArchiveRequest(operation: .extract, urls: [archive]))
            }
        }
        let output = try await ArchiveService.perform(ArchiveRequest(operation: .extract, urls: [archive]), password: password)
        #expect(try Data(contentsOf: output.appendingPathComponent("file.txt")) == Data(contentsOf: file))
    }

    @Test func cancellingConfigurationPreventsLaterSubmission() {
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: .compress, urls: [URL(fileURLWithPath: "/tmp/file")])])
        model.start()
        model.cancel()
        model.submitCompression(for: 0, format: .zip, level: .normal, password: nil)
        #expect(!model.rows[0].needsConfiguration)
        #expect(!model.isRunning)
        #expect(model.rows[0].output == nil)
        #expect(model.rows[0].error == AppLocalization.localized("Cancelled"))
        #expect(!model.shouldCloseAutomatically)
    }

    private func waitUntilIdle(_ model: ArchiveViewModel) async throws {
        for await running in model.$isRunning.values where !running { return }
        throw CancellationError()
    }

    @Test(arguments: [ArchiveOperation.encryptedZip, .encryptedSevenZip])
    func encryptedCreationWaitsForPasswordBeforeWriting(operation: ArchiveOperation) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-password-view-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file.txt")
        try Data("contents".utf8).write(to: file)
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: operation, urls: [file])])
        model.start()
        #expect(model.rows[0].needsPassword)
        #expect(!model.isRunning)
        #expect(!model.shouldCloseAutomatically)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["file.txt"])

        model.submitPassword(for: 0, password: operation == .encryptedSevenZip ? "中文密码" : "test-password")
        try await waitUntilIdle(model)
        #expect(model.rows[0].output != nil)
        #expect(!model.rows[0].needsPassword)
        #expect(model.rows[0].error == nil)
        #expect(model.shouldCloseAutomatically)
    }

    @Test(arguments: [ArchiveOperation.extract, .extractAndDelete])
    func passwordRetryPreservesOtherBatchResults(operation: ArchiveOperation) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-password-retry-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let locked = root.appendingPathComponent("locked.txt")
        let plain = root.appendingPathComponent("plain.txt")
        try Data("secret".utf8).write(to: locked)
        try Data("plain".utf8).write(to: plain)
        let encrypted = try await ArchiveService.perform(ArchiveRequest(operation: .encryptedZip, urls: [locked]), password: "password")
        let regular = try await ArchiveService.perform(ArchiveRequest(operation: .zip, urls: [plain]))
        let model = ArchiveViewModel(requests: [encrypted, regular].map { ArchiveRequest(operation: operation, urls: [$0]) })
        model.start()
        try await waitUntilIdle(model)
        #expect(model.rows[0].needsPassword)
        #expect(FileManager.default.fileExists(atPath: encrypted.path))
        let plainOutput = try #require(model.rows[1].output)
        #expect(!model.shouldCloseAutomatically)
        #expect(FileManager.default.fileExists(atPath: regular.path) == (operation == .extract))

        model.submitPassword(for: 0, password: "wrong")
        try await waitUntilIdle(model)
        #expect(model.rows[0].needsPassword)
        #expect(model.rows[0].output == nil)
        #expect(model.rows[0].error == ArchiveError.incorrectPassword.localizedDescription)
        #expect(!model.shouldCloseAutomatically)
        #expect(FileManager.default.fileExists(atPath: encrypted.path))

        model.submitPassword(for: 0, password: "password")
        try await waitUntilIdle(model)
        #expect(model.rows[0].output != nil)
        #expect(model.rows[0].error == nil)
        #expect(FileManager.default.fileExists(atPath: encrypted.path) == (operation == .extract))
        #expect(model.rows[1].output == plainOutput)
        #expect(model.shouldCloseAutomatically)
        #expect(try String(contentsOf: plainOutput.appendingPathComponent("plain.txt"), encoding: .utf8) == "plain")
    }

    @Test func deletionFailureKeepsExtractedOutputAvailable() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cat-delete-failure-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        try Data("contents".utf8).write(to: source)
        let archive = try await ArchiveService.perform(ArchiveRequest(operation: .zip, urls: [source]))
        try fm.setAttributes([.immutable: true], ofItemAtPath: archive.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: archive.path) }
        let model = ArchiveViewModel(requests: [ArchiveRequest(operation: .extractAndDelete, urls: [archive])])
        model.start()
        try await waitUntilIdle(model)
        let output = try #require(model.rows[0].output)
        #expect(try Data(contentsOf: output.appendingPathComponent("source.txt")) == Data("contents".utf8))
        #expect(fm.fileExists(atPath: archive.path))
        #expect(model.rows[0].error != nil)
        #expect(!model.rows[0].needsPassword)
        #expect(!model.shouldCloseAutomatically)
    }

    @Test func batchWithFailureRemainsOpenAfterOtherRowsSucceed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-auto-close-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("file.txt")
        try Data("contents".utf8).write(to: source)
        let model = ArchiveViewModel(requests: [
            ArchiveRequest(operation: .zip, urls: [source]),
            ArchiveRequest(operation: .extract, urls: [source], error: "Invalid archive")
        ])
        #expect(!model.shouldCloseAutomatically)
        model.start()
        #expect(!model.shouldCloseAutomatically)
        try await waitUntilIdle(model)
        #expect(model.rows[0].output != nil)
        #expect(model.rows[1].error == "Invalid archive")
        #expect(!model.shouldCloseAutomatically)
    }
}

/// Suspends workers until explicitly released, so scheduler assertions do not
/// depend on helper speed or the contents of the disk cache.
private actor ArchiveBatchGate {
    private(set) var started: [URL] = []
    private let starts = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var pending: [URL: CheckedContinuation<URL, any Error>] = [:]
    var pendingCount: Int { pending.count }

    func waitForStartedCount(_ count: Int) async throws {
        if started.count >= count { return }
        for await value in starts.stream where value >= count { return }
        throw CancellationError()
    }

    func perform(_ request: ArchiveRequest) async throws -> URL {
        let url = request.urls[0]
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            started.append(url)
            return try await withCheckedThrowingContinuation {
                pending[url] = $0
                starts.continuation.yield(started.count)
            }
        } onCancel: {
            Task { await self.cancel(url) }
        }
    }

    func complete(_ url: URL) {
        pending.removeValue(forKey: url)?.resume(returning: url.appendingPathExtension("output"))
    }

    private func cancel(_ url: URL) {
        pending.removeValue(forKey: url)?.resume(throwing: CancellationError())
    }
}
