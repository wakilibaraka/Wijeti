import XCTest
@testable import WijetiCore

final class WidgetDropDeliveryTests: XCTestCase {
    private var scratch: URL!
    private var widgets: URL!
    private var drops: URL!
    private var delivery: WidgetDropDelivery!
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-drops-\(UUID().uuidString)")
        widgets = scratch.appendingPathComponent("widgets")
        drops = scratch.appendingPathComponent("drops")
        try FileManager.default.createDirectory(at: widgets, withIntermediateDirectories: true)
        try writeWidget("DropTest.widget", manifest: #"{"drop":["image"]}"#)
        try writeWidget("Plain.widget", manifest: #"{"title":"Plain"}"#)
        try writeWidget("Files.widget", manifest: #"{"drop":["file","text"]}"#)
        delivery = WidgetDropDelivery(widgetDirectory: widgets, dropsDirectory: drops)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func writeWidget(_ folder: String, manifest: String) throws {
        let directory = widgets.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try manifest.write(to: directory.appendingPathComponent("widget.json"), atomically: true, encoding: .utf8)
        try "// widget".write(to: directory.appendingPathComponent("index.jsx"),
                              atomically: true, encoding: .utf8)
    }

    private func widgetID(_ folder: String) -> String {
        WidgetImporter.widgetID(for: widgets.appendingPathComponent(folder), root: widgets)
    }

    private func payload(_ folder: String, name: String = "photo.png",
                         mime: String = "image/png", data: Data? = nil, text: String? = nil) -> WidgetDropPayload {
        WidgetDropPayload(
            widgetID: widgetID(folder),
            text: text,
            files: data == nil ? [] : [.init(name: name, mime: mime, data: data!)]
        )
    }

    func testResolvesTheDeclaringWidgetByServerID() {
        XCTAssertEqual(delivery.resolveTarget(for: widgetID("DropTest.widget"))?.target.kinds, [.image])
        XCTAssertEqual(delivery.resolveTarget(for: widgetID("Files.widget"))?.target.kinds, [.file, .text])
        XCTAssertNil(delivery.resolveTarget(for: widgetID("Plain.widget")))
        XCTAssertNil(delivery.resolveTarget(for: "not-a-widget-index-jsx"))
    }

    func testDeclaredImageIsStagedInsideTheDropsDirectory() throws {
        let outcome = delivery.deliver(payload("DropTest.widget", data: png))
        guard case .delivered(let paths, _) = outcome, let path = paths.first else {
            return XCTFail("expected delivery, got \(outcome)")
        }
        XCTAssertTrue(path.hasPrefix(drops.standardizedFileURL.path))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), png)
        XCTAssertEqual((path as NSString).lastPathComponent, "photo.png")
    }

    func testUndeclaredKindIsRejectedInsteadOfStaged() {
        let pdf = delivery.deliver(payload("DropTest.widget", name: "brief.pdf",
                                           mime: "application/pdf", data: Data("%PDF".utf8)))
        XCTAssertFalse(pdf.wasDelivered)
        if case .rejected(let reason) = pdf {
            XCTAssertTrue(reason.contains("does not accept file"), reason)
        }

        let text = delivery.deliver(payload("DropTest.widget", text: "hello"))
        XCTAssertFalse(text.wasDelivered)
    }

    func testWidgetWithoutADropDeclarationRejectsEverything() {
        let outcome = delivery.deliver(payload("Plain.widget", data: png))
        XCTAssertFalse(outcome.wasDelivered)
        if case .rejected(let reason) = outcome {
            XCTAssertTrue(reason.contains("not a drop target"), reason)
        }
    }

    func testFileAndTextWidgetAcceptsBoth() {
        XCTAssertTrue(delivery.deliver(payload("Files.widget", name: "notes.txt",
                                               mime: "text/plain", data: Data("hi".utf8))).wasDelivered)
        XCTAssertTrue(delivery.deliver(payload("Files.widget", text: "hello")).wasDelivered)
    }

    func testTraversalNameIsFlattenedAndNeverEscapes() throws {
        let outcome = delivery.deliver(payload("DropTest.widget", name: "../../evil.png", data: png))
        guard case .delivered(let paths, _) = outcome, let path = paths.first else {
            return XCTFail("expected delivery, got \(outcome)")
        }
        XCTAssertTrue(path.hasPrefix(drops.standardizedFileURL.path + "/"))
        XCTAssertEqual((path as NSString).lastPathComponent, "evil.png")
    }

    func testDuplicateNamesGetDistinctFiles() throws {
        let outcome = delivery.deliver(WidgetDropPayload(
            widgetID: widgetID("DropTest.widget"),
            files: [
                .init(name: "shot.png", mime: "image/png", data: png),
                .init(name: "shot.png", mime: "image/png", data: png),
            ]
        ))
        guard case .delivered(let paths, _) = outcome else {
            return XCTFail("expected delivery, got \(outcome)")
        }
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(Set(paths).count, 2)
    }

    func testMissingPayloadRejected() {
        XCTAssertFalse(delivery.deliver(WidgetDropPayload(widgetID: widgetID("DropTest.widget"))).wasDelivered)
    }

    func testPayloadDecodesFromThePageMessage() {
        let message: [String: Any] = [
            "widgetID": "WeatherNow-widget-index-jsx",
            "text": "note",
            "files": [[
                "name": "a.png", "type": "image/png",
                "base64": png.base64EncodedString(),
            ]],
        ]
        let payload = WidgetDropPayload(dictionary: message)
        XCTAssertEqual(payload?.widgetID, "WeatherNow-widget-index-jsx")
        XCTAssertEqual(payload?.text, "note")
        XCTAssertEqual(payload?.files.first?.data, png)
        XCTAssertNil(WidgetDropPayload(dictionary: ["text": "no owner"]))
    }

    func testFileURLReadProducesAnImageFile() throws {
        let url = scratch.appendingPathComponent("on-disk.png")
        try png.write(to: url)
        let file = try XCTUnwrap(WidgetDropPayload.file(fromFileURL: url, maximumBytes: 1024))
        XCTAssertEqual(file.name, "on-disk.png")
        XCTAssertEqual(file.data, png)
        XCTAssertTrue(file.mime.hasPrefix("image/"))
        XCTAssertNil(WidgetDropPayload.file(fromFileURL: url, maximumBytes: 2))
    }

    func testKindInference() {
        XCTAssertEqual(WidgetDropDelivery.kind(mime: "image/heic", name: "x"), .image)
        XCTAssertEqual(WidgetDropDelivery.kind(mime: "", name: "x.JPG"), .image)
        XCTAssertEqual(WidgetDropDelivery.kind(mime: "text/plain", name: "x"), .text)
        XCTAssertEqual(WidgetDropDelivery.kind(mime: "application/pdf", name: "x.pdf"), .file)
    }
}
