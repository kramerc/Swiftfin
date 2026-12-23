import XCTest

final class CaptionTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAlways() {
        run(user: "always", expectsCaptions: true)
    }

    @MainActor
    func testNone() {
        run(user: "none", expectsCaptions: false)
    }

    @MainActor
    private func run(user: String, expectsCaptions: Bool) {
        let app = XCUIApplication()
        app.launch()
        let robot = Robot(app: app)

        addTeardownBlock { @MainActor in
            self.attach("\(user)-end")
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "\(user)-tree"
            tree.lifetime = .keepAlways
            self.add(tree)
        }

        robot.signIn(to: "http://127.0.0.1:8096", username: user)
        _ = robot.media()
        attach("\(user)-0-media")
        _ = robot.library("Live TV")
        sleep(3)
        attach("\(user)-1-livetv")
        robot.tap(robot.button("Channels"))
        sleep(3)
        attach("\(user)-2-channels")
        _ = robot.item("Caption Test")
        sleep(3)
        attach("\(user)-3-channel")
        _ = robot.play()
        sleep(10)
        burst("\(user)-4-start")

        toggle(robot, name: "\(user)-5", option: expectsCaptions ? "Off" : "On")
        burst("\(user)-6-toggled")
        toggle(robot, name: "\(user)-7", option: expectsCaptions ? "On" : "Off")
        burst("\(user)-8-restored")
    }

    @MainActor
    private func toggle(_ robot: Robot, name: String, option: String) {
        XCUIRemote.shared.press(.select)
        sleep(1)
        attach("\(name)-overlay")
        let button = robot.app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Subtitles'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "The subtitle button is missing")
        robot.focus(button)
        XCUIRemote.shared.press(.select)
        sleep(2)
        attach("\(name)-menu")
        let item = robot.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", option)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(option) is missing")
        robot.focus(item)
        XCUIRemote.shared.press(.select)
        sleep(8)
    }

    /// Captions show for more than two of every three seconds.
    @MainActor
    private func burst(_ name: String) {
        for index in 0 ..< 4 {
            attach("\(name)-\(index)")
            sleep(1)
        }
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .medium)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
