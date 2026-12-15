import Darwin
import Foundation
import Testing
@testable import SwitchUpdaterCore

@Suite("SwitchUpdater Core Tests")
struct SwitchUpdaterTests {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwitchUpdaterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("System and protected paths are rejected")
    func validateSafeTargetRejectsSystemPaths() {
        let service = SDCardService()
        #expect(throws: Error.self) {
            try service.validateSafeTarget(URL(fileURLWithPath: "/"))
        }
        #expect(throws: Error.self) {
            try service.validateSafeTarget(URL(fileURLWithPath: "/System"))
        }
        #expect(throws: Error.self) {
            try service.validateSafeTarget(FileManager.default.homeDirectoryForCurrentUser)
        }
    }

    @Test("Local zip unwraps nested directories and removes macOS junk")
    func localPackageUnwrapsNestedDirectoriesAndStripsJunk() async throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let sourceRoot = tempWorkspace.appendingPathComponent("raw-pack", isDirectory: true)
        let nested = sourceRoot.appendingPathComponent("大气层整合包/v1.8/atmosphere/contents", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("hekate".utf8).write(to: sourceRoot.appendingPathComponent("大气层整合包/v1.8/payload.bin"))
        try Data("junk".utf8).write(to: sourceRoot.appendingPathComponent("大气层整合包/v1.8/._payload.bin"))
        try Data("ds".utf8).write(to: sourceRoot.appendingPathComponent("大气层整合包/v1.8/.DS_Store"))

        let macosxDir = sourceRoot.appendingPathComponent("__MACOSX", isDirectory: true)
        try FileManager.default.createDirectory(at: macosxDir, withIntermediateDirectories: true)
        try Data("meta".utf8).write(to: macosxDir.appendingPathComponent("._payload.bin"))

        let zipURL = tempWorkspace.appendingPathComponent("pack.zip")
        try await ProcessRunner.runChecked(
            executable: "/usr/bin/ditto",
            arguments: ["-c", "-k", "--keepParent", sourceRoot.path, zipURL.path]
        )

        let prep = PackagePreparationService()
        let staged = try await prep.prepareLocalPackage(from: zipURL)
        defer { try? FileManager.default.removeItem(at: staged) }

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: staged.appendingPathComponent("atmosphere/contents").path))
        #expect(fm.fileExists(atPath: staged.appendingPathComponent("payload.bin").path))
        #expect(access(staged.appendingPathComponent("._payload.bin").path, F_OK) != 0)
        #expect(access(staged.appendingPathComponent(".DS_Store").path, F_OK) != 0)
        #expect(access(staged.appendingPathComponent("__MACOSX").path, F_OK) != 0)
    }

    @Test("Deployment preserves emuMMC, Nintendo, optional folders, and subconfigs")
    func deploymentPreservesCoreAndOptionalFoldersAndSubConfigs() async throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let fm = FileManager.default
        let sdURL = tempWorkspace.appendingPathComponent("FakeSD", isDirectory: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("emuMMC/RAW1"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("Nintendo/Contents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("JKSV/Zelda"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("atmosphere/hosts"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("bootloader"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("old_obsolete_dir"), withIntermediateDirectories: true)

        try Data("emu-data".utf8).write(to: sdURL.appendingPathComponent("emuMMC/RAW1/eMMC"))
        try Data("nintendo-data".utf8).write(to: sdURL.appendingPathComponent("Nintendo/Contents/game.nca"))
        try Data("save-data".utf8).write(to: sdURL.appendingPathComponent("JKSV/Zelda/save.bin"))
        try Data("custom-ini".utf8).write(to: sdURL.appendingPathComponent("bootloader/hekate_ipl.ini"))
        try Data("block-nintendo".utf8).write(to: sdURL.appendingPathComponent("atmosphere/hosts/emummc.txt"))
        try Data("old-payload".utf8).write(to: sdURL.appendingPathComponent("old_payload.bin"))
        try Data("mac-junk".utf8).write(to: sdURL.appendingPathComponent("Nintendo/._game.nca"))

        let stagedURL = tempWorkspace.appendingPathComponent("StagedPack", isDirectory: true)
        try fm.createDirectory(at: stagedURL.appendingPathComponent("atmosphere"), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedURL.appendingPathComponent("bootloader"), withIntermediateDirectories: true)
        try Data("new-package3".utf8).write(to: stagedURL.appendingPathComponent("atmosphere/package3"))
        try Data("new-payload".utf8).write(to: stagedURL.appendingPathComponent("payload.bin"))
        try fm.createDirectory(at: stagedURL.appendingPathComponent("Nintendo"), withIntermediateDirectories: true)

        let sdService = SDCardService()
        let volumeInfo = await sdService.inspectCustomFolder(at: sdURL)
        let deployService = DeploymentService()
        let options = DeploymentOptions(
            preserveTopLevelNames: ["emuMMC", "Nintendo", "JKSV"],
            preserveHekateIPLConfig: true,
            preserveAtmosphereHosts: true,
            cleanJunkAfterDeploy: true,
            stripExtendedAttributes: true
        )

        let plan = try deployService.buildUpdatePlan(
            targetVolume: volumeInfo,
            stagedRootURL: stagedURL,
            options: options
        )

        #expect(plan.itemsToDelete.contains("old_obsolete_dir"))
        #expect(plan.itemsToDelete.contains("old_payload.bin"))
        #expect(!plan.itemsToDelete.contains("emuMMC"))
        #expect(!plan.itemsToDelete.contains("Nintendo"))
        #expect(!plan.itemsToDelete.contains("JKSV"))
        #expect(!plan.itemsToInstall.contains("Nintendo"))

        let summary = try await deployService.executeUpdate(plan: plan, options: options) { _, _ in }

        #expect(summary != nil)
        #expect(summary?.removedDotUnderscoreCount == 1)
        #expect(try String(contentsOf: sdURL.appendingPathComponent("emuMMC/RAW1/eMMC")) == "emu-data")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("Nintendo/Contents/game.nca")) == "nintendo-data")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("JKSV/Zelda/save.bin")) == "save-data")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("bootloader/hekate_ipl.ini")) == "custom-ini")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("atmosphere/hosts/emummc.txt")) == "block-nintendo")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("atmosphere/package3")) == "new-package3")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("payload.bin")) == "new-payload")
        #expect(!fm.fileExists(atPath: sdURL.appendingPathComponent("old_obsolete_dir").path))
        #expect(!fm.fileExists(atPath: sdURL.appendingPathComponent("old_payload.bin").path))
        #expect(access(sdURL.appendingPathComponent("Nintendo/._game.nca").path, F_OK) != 0)
    }

    @Test("GitHub mirror prefix formats download URLs correctly")
    func gitHubMirrorPrefixFormatting() {
        let service = GitHubReleaseService()
        let raw = URL(string: "https://github.com/Atmosphere-NX/Atmosphere/releases/download/1.8.0/atmosphere.zip")!
        let mirrored = service.applyMirror(raw, prefix: "https://ghfast.top")
        #expect(
            mirrored.absoluteString ==
            "https://ghfast.top/https://github.com/Atmosphere-NX/Atmosphere/releases/download/1.8.0/atmosphere.zip"
        )
        #expect(service.applyMirror(raw, prefix: "   ") == raw)

        let directCDN = URL(string: "https://download.nswiki.cn/hahappify/xlcj/atmosphere.zip")!
        #expect(service.applyMirror(directCDN, prefix: "https://ghfast.top") == directCDN)
    }

    @Test("PackSourceStore loads built-in Chinese packs, saves custom source, and restores defaults")
    func packSourceStoreCRUDAndDefaults() throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let store = PackSourceStore(configDirectoryURL: tempWorkspace)
        let initial = try store.loadSources()
        #expect(initial.count == 6)
        #expect(initial.contains(where: { $0.id == "xlcj-nswiki-pack" && $0.directURL == "https://download.nswiki.cn/hahappify/xlcj/atmosphere.zip" }))
        #expect(initial.contains(where: { $0.owner == "rumla3434" && $0.repo == "Atmosphere-Stable" }))
        #expect(initial.contains(where: { $0.owner == "zghenhen" && $0.repo == "Atmosphere-AIO" }))
        #expect(FileManager.default.fileExists(atPath: store.configFileURL.path))
        #expect(FileManager.default.fileExists(atPath: store.guideFileURL.path))

        let custom = PackSourceDefinition(
            id: "my-custom",
            name: "我的整合包",
            description: "自定义来源",
            languageTag: "中文",
            kind: .directArchiveURL,
            directURL: "https://example.com/pack.zip",
            isBuiltIn: false
        )
        try store.saveSources([custom])
        let reloaded = try store.loadSources()
        #expect(reloaded.count == 1)
        #expect(reloaded.first?.id == "my-custom")

        let restored = try store.restoreBuiltInDefaults(mergingWith: reloaded)
        #expect(restored.count == 7)
        #expect(restored.first?.id == "xlcj-nswiki-pack")
        #expect(restored.first?.name == "Hahappify 整合包（nswiki 国内直链）")
        #expect(restored.contains(where: { $0.id == "my-custom" }))
    }

    @Test("GitHubReleaseService matches archive assets by keyword including .7z")
    func archiveAssetMatching() {
        let service = GitHubReleaseService()
        let release = GitHubReleaseInfo(
            id: 1,
            tagName: "1.12.3",
            name: "1.12.3",
            isPreRelease: false,
            publishedAt: "2026-12-14T00:00:00Z",
            htmlURL: URL(string: "https://github.com/example/repo")!,
            assets: [
                GitHubAssetInfo(id: 10, name: "notes.txt", downloadURL: URL(string: "https://example.com/notes.txt")!, size: 100),
                GitHubAssetInfo(id: 11, name: "SwitchSD-ldn_mitm.zip", downloadURL: URL(string: "https://example.com/a.zip")!, size: 1000),
                GitHubAssetInfo(id: 12, name: "AMS1.12.3-Stable.7z", downloadURL: URL(string: "https://example.com/b.7z")!, size: 2000)
            ]
        )

        let sevenZ = service.matchingArchiveAssets(in: release, keyword: ".7z")
        #expect(sevenZ.map(\.name) == ["AMS1.12.3-Stable.7z"])

        let allArchives = service.matchingArchiveAssets(in: release, keyword: nil)
        #expect(allArchives.count == 2)
    }

    @Test("SDCardService preserves JKSV & warmboot_mariko by default, leaves themes optional")
    func sdCardPreserveDefaultsForToolsAndData() throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let fm = FileManager.default
        for folder in ["emuMMC", "Nintendo", "JKSV", "themes", "warmboot_mariko", "atmosphere"] {
            try fm.createDirectory(at: tempWorkspace.appendingPathComponent(folder), withIntermediateDirectories: true)
        }

        let items = try SDCardService().scanPreserveItems(at: tempWorkspace)
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name.lowercased(), $0) })

        #expect(byName["emummc"]?.isCoreProtected == true)
        #expect(byName["nintendo"]?.isCoreProtected == true)
        #expect(byName["jksv"]?.isSelected == true)
        #expect(byName["warmboot_mariko"]?.isSelected == true)
        #expect(byName["themes"]?.isSelected == false)
        #expect(byName["atmosphere"]?.isSelected == false)
    }

    @Test("MtpService filters Mac junk files and identifies DBI virtual install storages")
    func mtpHelpersAndDBIStorageDetection() {
        #expect(MtpService.isMacJunkPath(URL(fileURLWithPath: "/tmp/.DS_Store")) == true)
        #expect(MtpService.isMacJunkPath(URL(fileURLWithPath: "/tmp/._game.nsp")) == true)
        #expect(MtpService.isMacJunkPath(URL(fileURLWithPath: "/tmp/game.nsp")) == false)

        let dbiInstall = MtpStorageItem(
            id: 1,
            description: "MicroSD install",
            volumeIdentifier: "",
            maxCapacity: 0,
            freeSpaceInBytes: 0
        )
        let sdCard = MtpStorageItem(
            id: 2,
            description: "External SD Card",
            volumeIdentifier: "",
            maxCapacity: 128_000_000_000,
            freeSpaceInBytes: 64_000_000_000
        )
        #expect(dbiInstall.isDBIVirtualInstallStorage == true)
        #expect(sdCard.isDBIVirtualInstallStorage == false)
    }

    @Test("SnapshotService backs up CFW files excluding emuMMC/Nintendo and restores cleanly")
    func snapshotCreateAndRestore() async throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let fm = FileManager.default
        let sdURL = tempWorkspace.appendingPathComponent("SD", isDirectory: true)
        let snapsURL = tempWorkspace.appendingPathComponent("Snapshots", isDirectory: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("emuMMC"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("Nintendo"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("atmosphere"), withIntermediateDirectories: true)
        try Data("emu".utf8).write(to: sdURL.appendingPathComponent("emuMMC/raw.bin"))
        try Data("game".utf8).write(to: sdURL.appendingPathComponent("Nintendo/title.nca"))
        try Data("v1".utf8).write(to: sdURL.appendingPathComponent("atmosphere/package3"))
        try Data("old-pay".utf8).write(to: sdURL.appendingPathComponent("payload.bin"))

        let service = SnapshotService(snapshotsRootURL: snapsURL)
        let snap = try await service.createSnapshot(
            from: sdURL,
            volumeName: "SWITCH_SD",
            itemsToBackup: ["atmosphere", "payload.bin", "emuMMC", "Nintendo"],
            note: "test backup"
        )

        #expect(snap.backedUpItems == ["atmosphere", "payload.bin"])
        #expect(try service.listSnapshots().count == 1)

        // Mutate SD card CFW files
        try Data("v2-broken".utf8).write(to: sdURL.appendingPathComponent("atmosphere/package3"))
        try fm.removeItem(at: sdURL.appendingPathComponent("payload.bin"))

        // Restore snapshot
        _ = try await service.restoreSnapshot(
            snap,
            to: sdURL,
            preserveTopLevelNames: ["emuMMC", "Nintendo"]
        )

        #expect(try String(contentsOf: sdURL.appendingPathComponent("atmosphere/package3")) == "v1")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("payload.bin")) == "old-pay")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("emuMMC/raw.bin")) == "emu")
        #expect(try String(contentsOf: sdURL.appendingPathComponent("Nintendo/title.nca")) == "game")
    }

    @Test("CrashReportService parses crash logs and disables conflicting module")
    func crashReportParsingAndDisable() throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let fm = FileManager.default
        let sdURL = tempWorkspace.appendingPathComponent("SD", isDirectory: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("atmosphere/crash_reports"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sdURL.appendingPathComponent("atmosphere/contents/420000000007e51a/flags"), withIntermediateDirectories: true)
        try Data().write(to: sdURL.appendingPathComponent("atmosphere/contents/420000000007e51a/flags/boot2.flag"))

        let logText = """
        Atmosphère Crash Report (v1.8):
        Result:                0xFFE (std::abort)
        Atmosphère:            1.8.0-master
        Program ID:            420000000007e51a
        Error Desc:            std::abort() called (0xffe)
        """
        try logText.write(
            to: sdURL.appendingPathComponent("atmosphere/crash_reports/01700000000_420000000007e51a.log"),
            atomically: true,
            encoding: .utf8
        )

        let service = CrashReportService()
        let result = try service.scanCrashReports(at: sdURL)
        #expect(result.reports.count == 1)
        let report = try #require(result.reports.first)
        #expect(report.programID == "420000000007e51a")
        #expect(report.moduleFolderExists == true)
        #expect(report.moduleBootFlagActive == true)
        #expect(report.severity == .high)

        try service.disableModule(programID: "420000000007e51a", at: sdURL)
        #expect(!fm.fileExists(atPath: sdURL.appendingPathComponent("atmosphere/contents/420000000007e51a/flags/boot2.flag").path))
        #expect(fm.fileExists(atPath: sdURL.appendingPathComponent("atmosphere/contents/420000000007e51a/flags/boot2.flag.disabled").path))
    }

    @Test("ThemeSourceStore initializes built-in Themezer sources and ThemeService stages local .nxtheme/.zip")
    func themeSourceStoreDefaultsAndLocalStage() async throws {
        let tempWorkspace = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempWorkspace) }

        let store = ThemeSourceStore(configDirectoryURL: tempWorkspace)
        let sources = try store.loadSources()
        #expect(sources.count == 5)
        #expect(sources.contains(where: { $0.kind == .themezerPopularPacks }))
        #expect(sources.contains(where: { $0.kind == .themezerTrendingPacks }))

        let nxtheme = tempWorkspace.appendingPathComponent("MyCoolTheme.nxtheme")
        try Data("nxtheme-bytes".utf8).write(to: nxtheme)

        let staged = try await ThemeService().stageLocalTheme(from: nxtheme)
        defer { try? FileManager.default.removeItem(at: staged) }
        #expect(FileManager.default.fileExists(atPath: staged.appendingPathComponent("MyCoolTheme/MyCoolTheme.nxtheme").path))
    }
}
