import XCTest
@testable import WijetiCore

/// Phase 1b: the native preset renderer. These fail if a kind stops being routed or drawn.
final class NativeWidgetTests: XCTestCase {
    /// The presets `Resources/presets` actually ships. `GettingStarted` is onboarding, not a widget.
    private let shipped = [
        "WeatherNow.widget", "NowPlaying.widget", "DigitalClock.widget",
        "liquid-glass-calendar.widget", "BatteryAndCpuRam.widget", "DiskLoad.widget",
        "DayProgress.widget", "SongLyrics.widget", "CryptoTicker.widget",
        "QuoteOfTheDay.widget", "Magic8Ball.widget",
        "FlipClock.widget", "PhotoFrame.widget", "SystemTelemetry.widget",
        "GPULoad.widget", "NetworkSpeed.widget"
    ]

    // MARK: - Routing

    func testEveryShippedPresetHasANativeKind() {
        for id in shipped {
            XCTAssertNotNil(NativeWidgetRouting.kind(forPresetID: id), "\(id) lost its native renderer")
        }
        // Every routed preset must also be drawable, not just mapped.
        for id in shipped {
            let kind = NativeWidgetRouting.kind(forPresetID: id)!
            XCTAssertFalse(NativeWidgetStyle.style(for: kind).accentHex.isEmpty)
            XCTAssertGreaterThan(NativeWidgetLayout.size(for: kind).width, 0)
        }
    }

    func testGettingStartedIsNotAWidget() {
        XCTAssertNil(NativeWidgetRouting.kind(forPresetID: "GettingStarted.jsx"))
        XCTAssertNil(NativeWidgetRouting.kind(forPresetID: "GettingStarted"))
    }

    func testInstalledWidgetPathsResolve() {
        XCTAssertEqual(NativeWidgetRouting.kind(for: "WeatherNow.widget/index.jsx"), .weather)
        XCTAssertEqual(NativeWidgetRouting.kind(for: "/Users/x/widgets/WeatherNow.widget/index"), .weather)
        XCTAssertEqual(NativeWidgetRouting.kind(for: "NowPlaying.widget"), .nowPlaying)
        XCTAssertNil(NativeWidgetRouting.kind(for: "my-imported-thing.jsx"))
    }

    func testServerFlattenedIDsResolveThroughTheirFilePath() {
        // What `GET /state/` actually returns for a bundled preset folder.
        let plan = NativeRenderPlan.plan(
            widgets: [
                (id: "WeatherNow-widget-index-jsx",
                 path: "/tmp/w/WeatherNow.widget/index.jsx")
            ],
            settings: { _ in WidgetSettings() },
            screen: 1,
            layer: .foreground
        )
        XCTAssertEqual(plan, .native(kinds: [.weather]))
        XCTAssertNil(NativeWidgetRouting.kind(for: "WeatherNow-widget-index-jsx"))
        XCTAssertEqual(
            NativeWidgetRouting.kind(for: "WeatherNow-widget-index-jsx",
                                      filePath: "/tmp/w/WeatherNow.widget/index.jsx"),
            .weather
        )
    }

    func testInlineWidgetKindsMatchKatiKatiNotchSupport() {
        XCTAssertEqual(NativeWidgetKind.digitalClock.inlineKind, .clock)
        XCTAssertEqual(NativeWidgetKind.flipClock.inlineKind, .clock)
        XCTAssertEqual(NativeWidgetKind.dayProgress.inlineKind, .dayProgress)
        for kind in NativeWidgetKind.allCases where ![.digitalClock, .flipClock, .dayProgress].contains(kind) {
            XCTAssertNil(kind.inlineKind, "\(kind) has no inline renderer")
        }
    }

    // MARK: - Tokens

    func testEveryKindHasItsOwnAestheticTokens() {
        let looks = NativeWidgetKind.allCases.map {
            let style = NativeWidgetStyle.style(for: $0)
            return "\(style.accentHex)-\(style.surfaceHex)-\(style.cornerRadius)-\(style.usesBlur)"
        }
        XCTAssertEqual(Set(looks).count, looks.count, "two kinds share a look, so the pack is not a pack")
        for kind in NativeWidgetKind.allCases {
            XCTAssertTrue(NativeWidgetStyle.style(for: kind).accentHex.hasPrefix("#"))
        }
    }

    // MARK: - Content

    func testEveryKindProducesItsOwnContent() {
        let data = NativeWidgetData(
            cityName: "Lisbon", temperatureCelsius: 21, condition: "Clear",
            highCelsius: 24, lowCelsius: 15, trackTitle: "Nightcall", artist: "Kavinsky",
            album: "OutRun", isPlaying: true, nextEventTitle: "Standup",
            nextEventStart: Date(timeIntervalSince1970: 1_800_000_000),
            batteryLevel: 0.5, cpuLoad: 0.25, diskFreeGigabytes: 120,
            quote: "Stay hungry", eightBallAnswer: "Yes", lyricLine: "I'm giving you a night call",
            cryptoPrice: "$68,000"
        )
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        for kind in NativeWidgetKind.allCases {
            let content = NativeWidgetModel.content(for: kind, data: data, at: date)
            switch (kind, content) {
            case (.weather, .weather(let city, let temp, _, _)):
                XCTAssertEqual(city, "Lisbon")
                XCTAssertEqual(temp, "21°")
            case (.nowPlaying, .nowPlaying(let title, let artist, let playing)):
                XCTAssertEqual(title, "Nightcall")
                XCTAssertEqual(artist, "Kavinsky")
                XCTAssertTrue(playing)
            case (.digitalClock, .clock(let time, let day)):
                XCTAssertFalse(time.isEmpty)
                XCTAssertFalse(day.isEmpty)
            case (.calendar, .calendar(_, _, let next, _)):
                XCTAssertEqual(next, "Standup")
            case (.battery, .battery(let percent, let cpu, let level)):
                XCTAssertEqual(percent, "50%")
                XCTAssertEqual(cpu, "25%")
                XCTAssertEqual(level, 0.5, accuracy: 0.0001)
            case (.diskLoad, .disk(let free, _)):
                XCTAssertEqual(free, "120.0 GB free")
            case (.dayProgress, .dayProgress(_, let fraction, _)):
                XCTAssertTrue((0...1).contains(fraction))
            case (.lyrics, .lyrics(let line, _)):
                XCTAssertEqual(line, "I'm giving you a night call")
            case (.crypto, .crypto(let price, _)):
                XCTAssertEqual(price, "$68,000")
            case (.quote, .quote(let text, _)):
                XCTAssertEqual(text, "Stay hungry")
            case (.magic8Ball, .magic8Ball(let answer)):
                XCTAssertEqual(answer, "Yes")
            case (.flipClock, .flipClock(let hours, let minutes, _, _)):
                XCTAssertEqual(hours.count, 2)
                XCTAssertEqual(minutes.count, 2)
            case (.photo, .photo(let path, let caption)):
                XCTAssertNil(path, "no source was configured")
                XCTAssertEqual(caption, "")
            case (.systemTelemetry, .systemTelemetry(_, _, _, _, _, _, _, _, _, _, _, _)):
                break
            case (.networkSpeed, .networkSpeed(let down, let up, let caption)):
                // No counters in this fixture, so the card says it is measuring, not "0 B/s".
                XCTAssertEqual(down, NativeWidgetModel.placeholder)
                XCTAssertEqual(up, NativeWidgetModel.placeholder)
                XCTAssertEqual(caption, "Measuring…")
            case (.gpu, .gpu(let utilization, let fraction, let level, let caption)):
                // No telemetry was supplied, so the card must not invent a reading.
                XCTAssertEqual(utilization, NativeWidgetModel.placeholder)
                XCTAssertEqual(fraction, 0)
                XCTAssertEqual(level, .normal)
                XCTAssertEqual(caption, "Unavailable on this Mac")
            default:
                XCTFail("\(kind) returned \(content) — the wrong card for its kind")
            }
        }
    }

    // MARK: - GPU

    func testGPUCardPrintsAMeasuredValue() {
        guard case .gpu(let utilization, let fraction, let level, let caption) =
            NativeWidgetModel.content(for: .gpu, data: NativeWidgetData(gpuUtilization: 0.42), at: Date())
        else { return XCTFail("gpu kind did not produce a GPU card") }
        XCTAssertEqual(utilization, "42%")
        XCTAssertEqual(fraction, 0.42, accuracy: 0.0001)
        XCTAssertEqual(level, .normal)
        XCTAssertEqual(caption, "GPU utilization")
    }

    func testGPUUnavailableIsNeverZeroPercent() {
        guard case .gpu(let utilization, _, _, let caption) =
            NativeWidgetModel.content(for: .gpu, data: NativeWidgetData(), at: Date())
        else { return XCTFail("gpu kind did not produce a GPU card") }
        XCTAssertEqual(utilization, NativeWidgetModel.placeholder)
        XCTAssertEqual(caption, "Unavailable on this Mac")
    }

    func testGPULevelOnlyWarnsWhenPinned() {
        XCTAssertEqual(TelemetryThresholds.gpuLevel(0.2), .normal)
        XCTAssertEqual(TelemetryThresholds.gpuLevel(TelemetryThresholds.gpuSaturated), .warning)
        XCTAssertEqual(TelemetryThresholds.gpuLevel(nil), .normal)
    }

    /// The idle-cost rule in one assertion: only the GPU card asks for a driver read.
    func testOnlyTheGPUCardRequestsADriverRead() {
        XCTAssertTrue(NativeWidgetKind.gpu.samplesGPU)
        XCTAssertTrue(NativeWidgetKind.requestsGPU([.weather, .gpu]))
        XCTAssertFalse(NativeWidgetKind.requestsGPU([.weather, .systemTelemetry, .nowPlaying]))
        XCTAssertFalse(NativeWidgetKind.requestsGPU([]))
    }

    /// Full telemetry is the expensive read, so only the card that displays it may request it.
    func testOnlyTheSystemTelemetryCardRequestsTheFullTelemetryRead() {
        XCTAssertTrue(NativeWidgetKind.systemTelemetry.samplesTelemetry)
        XCTAssertTrue(NativeWidgetKind.requestsTelemetry([.weather, .systemTelemetry]))
        XCTAssertFalse(NativeWidgetKind.requestsTelemetry([.weather, .gpu, .networkSpeed, .battery]))
        XCTAssertFalse(NativeWidgetKind.requestsTelemetry([]))
        XCTAssertTrue(NativeWidgetKind.requestsNetworkRate([.networkSpeed]))
        XCTAssertTrue(NativeWidgetKind.requestsNetworkRate([.systemTelemetry]))
        XCTAssertFalse(NativeWidgetKind.requestsNetworkRate([.weather, .gpu]))
    }

    // MARK: - Network speed

    func testNetworkCardPrintsBothDirections() {
        guard case .networkSpeed(let down, let up, let caption) = NativeWidgetModel.content(
            for: .networkSpeed,
            data: NativeWidgetData(
                networkDownBytesPerSecond: 1_572_864,
                networkUpBytesPerSecond: 102_400
            ),
            at: Date()
        ) else { return XCTFail("networkSpeed kind did not produce a network card") }
        XCTAssertEqual(down, "1.5 MB/s")
        XCTAssertEqual(up, "100.0 KB/s")
        XCTAssertEqual(caption, "Download · Upload")
    }

    func testNetworkCardSaysItIsMeasuringBeforeItHasTwoSamples() {
        guard case .networkSpeed(let down, let up, let caption) = NativeWidgetModel.content(
            for: .networkSpeed, data: NativeWidgetData(), at: Date()
        ) else { return XCTFail("networkSpeed kind did not produce a network card") }
        XCTAssertEqual(down, NativeWidgetModel.placeholder)
        XCTAssertEqual(up, NativeWidgetModel.placeholder)
        XCTAssertEqual(caption, "Measuring…")
    }

    /// A zero reading is real (an idle link), so it must print as a rate, not as "—".
    func testNetworkCardPrintsZeroAsAZeroRate() {
        guard case .networkSpeed(let down, let up, _) = NativeWidgetModel.content(
            for: .networkSpeed,
            data: NativeWidgetData(networkDownBytesPerSecond: 0, networkUpBytesPerSecond: 0),
            at: Date()
        ) else { return XCTFail("networkSpeed kind did not produce a network card") }
        XCTAssertEqual(down, "0 B/s")
        XCTAssertEqual(up, "0 B/s")
    }

    func testNetworkSpeedWidgetIsRoutedAndIsASystemReadout() {
        XCTAssertEqual(NativeWidgetRouting.kind(forPresetID: "NetworkSpeed.widget"), .networkSpeed)
        XCTAssertEqual(WidgetRoleResolver.role(for: .networkSpeed), .system)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "NetworkSpeed.widget"), .system)
    }

    func testEmptyDataStillDrawsSomethingReadable() {
        let content = NativeWidgetModel.content(for: .nowPlaying, data: NativeWidgetData(), at: Date())
        guard case .nowPlaying(let title, _, let playing) = content else {
            return XCTFail("wrong content for nowPlaying")
        }
        XCTAssertEqual(title, "Nothing playing")
        XCTAssertFalse(playing)
    }

    // MARK: - Layout

    func testLayoutIsDeterministicAndInsideTheCanvas() {
        let kinds: [NativeWidgetKind] = [.weather, .nowPlaying, .calendar]
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let first = NativeWidgetLayout.placements(for: kinds, canvas: canvas)
        let second = NativeWidgetLayout.placements(for: kinds, canvas: canvas)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.map(\.kind), kinds)
        for placement in first {
            XCTAssertGreaterThanOrEqual(placement.x, NativeWidgetLayout.margin)
            XCTAssertLessThanOrEqual(placement.x + placement.width, canvas.width)
        }
        // Cards never overlap, in any direction.
        for (index, a) in first.enumerated() {
            for b in first.dropFirst(index + 1) {
                let overlapsX = a.x < b.x + b.width && b.x < a.x + a.width
                let overlapsY = a.y < b.y + b.height && b.y < a.y + a.height
                XCTAssertFalse(overlapsX && overlapsY, "\(a.kind) overlaps \(b.kind)")
            }
        }
    }

    // MARK: - Render plan

    func testAllNativeLayerPlansNatively() {
        let ids = ["WeatherNow.widget", "NowPlaying.widget"]
        let plan = NativeRenderPlan.plan(
            widgetIDs: ids,
            settings: { _ in WidgetSettings() },
            screen: 1,
            layer: .foreground
        )
        XCTAssertEqual(plan, .native(kinds: [.nowPlaying, .weather]))
    }

    func testImportedWidgetSplitsTheLayerInsteadOfSendingItAllToThePage() {
        let plan = NativeRenderPlan.plan(
            widgetIDs: ["WeatherNow.widget", "mine.jsx"],
            settings: { _ in WidgetSettings() },
            screen: 1,
            layer: .foreground
        )
        XCTAssertEqual(plan, .mixed(kinds: [.weather], web: ["mine.jsx"]))
    }

    func testImportedWidgetAloneStillUsesTheWebPage() {
        let plan = NativeRenderPlan.plan(
            widgetIDs: ["mine.jsx", "also-mine.jsx"],
            settings: { _ in WidgetSettings() },
            screen: 1,
            layer: .foreground
        )
        XCTAssertEqual(plan, .web(reason: "also-mine.jsx"))
    }

    func testHiddenOrOtherLayerWidgetsAreNotCounted() {
        let settings: [String: WidgetSettings] = [
            "WeatherNow.widget": WidgetSettings(hidden: true),
            "NowPlaying.widget": WidgetSettings(inBackground: true)
        ]
        let plan = NativeRenderPlan.plan(
            widgetIDs: Array(settings.keys),
            settings: { settings[$0] ?? WidgetSettings() },
            screen: 1,
            layer: .foreground
        )
        XCTAssertEqual(plan, .empty)
    }

    // MARK: - Shared data

    func testSharedDataMapsIntoTheCards() throws {
        let shared = SharedData(
            weather: WeatherSnapshot(temperatureCelsius: 17, symbol: "cloud.fill", condition: "Cloudy", place: "Porto", units: "metric"),
            nowPlaying: NowPlayingSnapshot(title: "Teardrop", artist: "Massive Attack", album: "Mezzanine", isPlaying: true, elapsed: 12, duration: 300),
            calendarEvents: []
        )
        let data = NativeWidgetData.from(shared: shared, cpuLoad: 0.1)
        XCTAssertEqual(data.cityName, "Porto")
        XCTAssertEqual(data.temperatureCelsius, 17)
        XCTAssertEqual(data.trackTitle, "Teardrop")
        XCTAssertTrue(data.isPlaying)
        XCTAssertEqual(data.cpuLoad, 0.1)

        guard case .weather(let city, let temp, let condition, _) =
            NativeWidgetModel.content(for: .weather, data: data, at: Date()) else {
            return XCTFail("weather kind did not produce weather content")
        }
        XCTAssertEqual(city, "Porto")
        XCTAssertEqual(temp, "17°")
        XCTAssertEqual(condition, "Cloudy")
    }

    func testMissingSharedBlockLeavesPlaceholders() {
        let data = NativeWidgetData.from(shared: nil)
        guard case .weather(_, let temp, _, _) =
            NativeWidgetModel.content(for: .weather, data: data, at: Date()) else {
            return XCTFail("weather kind did not produce weather content")
        }
        XCTAssertEqual(temp, NativeWidgetModel.placeholder)
    }

    // MARK: - Design tokens

    func testEveryCardPaletteClearsContrastForItsType() {
        for kind in NativeWidgetKind.allCases {
            let style = NativeWidgetStyle.style(for: kind)
            XCTAssertGreaterThanOrEqual(style.primaryTextContrast, 4.5,
                                        "\(kind) primary text is below AA")
            XCTAssertGreaterThanOrEqual(style.secondaryTextContrast, 4.5,
                                        "\(kind) secondary text is below AA")
            XCTAssertGreaterThanOrEqual(style.accentContrast, 4.5,
                                        "\(kind) accent text is below AA")
        }
    }

    func testOnePaddingTokenIsUsedForEveryInsetCard() {
        XCTAssertEqual(NativeWidgetStyle.cardPadding, 16)
    }

    func testContrastMathsMatchesTheKnownRatios() {
        // White on black is the 21:1 ceiling; a colour against itself is 1:1.
        XCTAssertEqual(NativeWidgetStyle.contrast(foregroundHex: "#FFFFFF", backgroundHex: "#000000") ?? 0,
                       21, accuracy: 0.01)
        XCTAssertEqual(NativeWidgetStyle.contrast(foregroundHex: "#123456", backgroundHex: "#123456") ?? 0,
                       1, accuracy: 0.001)
        XCTAssertNil(NativeWidgetStyle.contrast(foregroundHex: "nope", backgroundHex: "#000000"))
    }
}
