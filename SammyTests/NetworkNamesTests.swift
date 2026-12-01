import XCTest
@testable import Sammy

@MainActor
final class NetworkNamesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyNames-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testGenericNames() {
        for _ in 0..<100 {
            let laptop = ComputerNames.generic(isLaptop: true, avoiding: "MacBook Air")
            XCTAssertTrue(ComputerNames.laptops.contains(laptop))
            XCTAssertNotEqual(laptop, "MacBook Air")
            XCTAssertTrue(ComputerNames.desktops.contains(ComputerNames.generic(isLaptop: false, avoiding: "")))
        }
        XCTAssertTrue(ComputerNames.isGeneric("Mac mini"))
        XCTAssertFalse(ComputerNames.isGeneric("Jane's Mac mini"))
        XCTAssertTrue(ComputerNames.includesOwner("Jane's MacBook Pro", fullName: ""))
        XCTAssertTrue(ComputerNames.includesOwner("Jane’s MacBook Pro", fullName: ""))
        XCTAssertTrue(ComputerNames.includesOwner("JANE-MBP", fullName: "Jane Appleseed"))
        XCTAssertFalse(ComputerNames.includesOwner("Studio", fullName: "Jo Li"), "Parts shorter than three letters don't count")
        XCTAssertFalse(ComputerNames.includesOwner("MacBook Pro", fullName: "Pro Mac"))
    }

    func testValidNames() {
        XCTAssertTrue(ComputerNames.isValid(NetworkNames(computer: "Jane's MacBook Pro", local: "Janes-MacBook-Pro", host: "janes-mbp.local")))
        XCTAssertFalse(ComputerNames.isValid(NetworkNames(computer: "  ", local: "Mac", host: nil)))
        XCTAssertFalse(ComputerNames.isValid(NetworkNames(computer: "Mac\n", local: "Mac", host: nil)))
        XCTAssertFalse(ComputerNames.isValid(NetworkNames(computer: "Mac", local: "Mac; rm", host: nil)))
        XCTAssertFalse(ComputerNames.isValid(NetworkNames(computer: "Mac", local: "Mac", host: "-x")))
        XCTAssertEqual(AdminCommand.hostName("MacBook-Pro").arguments, [["/usr/sbin/scutil", "--set", "HostName", "MacBook-Pro"]])
    }

    /// The fake Mac: what `scutil --get` answers, and what an accepted password changes.
    private func makeModel(host: String?, admin: FakeAdminRunner = FakeAdminRunner(), isDryRun: Bool = false) -> (NetworkNamesModel, FakeCommands) {
        let commands = FakeCommands()
        commands.set(.scutil, ["--get", "ComputerName"], "Jane's MacBook Pro\n")
        commands.set(.scutil, ["--get", "LocalHostName"], "Janes-MacBook-Pro\n")
        commands.set(.scutil, ["--get", "HostName"], status: host == nil ? 1 : 0, host.map { $0 + "\n" } ?? "HostName: not set\n")
        admin.onRun = { steps in
            for step in steps.joined() {
                switch step {
                case .computerName(let name, let local):
                    commands.set(.scutil, ["--get", "ComputerName"], name + "\n")
                    commands.set(.scutil, ["--get", "LocalHostName"], local + "\n")
                case .hostName(let name):
                    commands.set(.scutil, ["--get", "HostName"], name + "\n")
                default: break
                }
            }
        }
        let model = NetworkNamesModel(commands: commands, admin: admin, defaults: defaults, isDryRun: isDryRun)
        model.verifyDelay = .zero
        return (model, commands)
    }

    /// A generic name replaces all three names, and Restore puts the ones before back, even
    /// after Sammy is opened again.
    func testGenericNameAndRestore() async {
        let admin = FakeAdminRunner()
        let (model, commands) = makeModel(host: "janes-mbp", admin: admin)
        await model.read()
        XCTAssertEqual(model.names, NetworkNames(computer: "Jane's MacBook Pro", local: "Janes-MacBook-Pro", host: "janes-mbp"))
        XCTAssertFalse(model.canRestore)

        await model.useGeneric("MacBook Air")
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(admin.calls.first?.steps, [[.computerName("MacBook Air", localHostName: "MacBook-Air"), .hostName("MacBook-Air")]])
        XCTAssertEqual(model.names, NetworkNames(computer: "MacBook Air", local: "MacBook-Air", host: "MacBook-Air"))
        XCTAssertTrue(model.canRestore)

        // A second generic name keeps the very first names to restore.
        await model.useGeneric("MacBook")
        XCTAssertEqual(model.original?.computer, "Jane's MacBook Pro")

        let reopened = NetworkNamesModel(commands: commands, admin: admin, defaults: defaults, isDryRun: false)
        await reopened.read()
        XCTAssertTrue(reopened.canRestore, "Kept between launches")
        await reopened.restore()
        XCTAssertNil(reopened.errorMessage)
        XCTAssertEqual(admin.calls.last?.steps, [[.computerName("Jane's MacBook Pro", localHostName: "Janes-MacBook-Pro"), .hostName("janes-mbp")]])
        XCTAssertEqual(reopened.names?.computer, "Jane's MacBook Pro")
        XCTAssertNil(reopened.original)
        XCTAssertFalse(reopened.canRestore)
        XCTAssertNil(defaults.object(forKey: "network.originalNames"))
    }

    /// With no hostname set, none is set; macOS adding "-2" for a name in use still counts.
    func testNoHostNameAndNameInUse() async {
        let admin = FakeAdminRunner()
        let (model, commands) = makeModel(host: nil, admin: admin)
        await model.read()
        XCTAssertNil(model.names?.host)
        admin.onRun = { _ in
            commands.set(.scutil, ["--get", "ComputerName"], "Mac mini\n")
            commands.set(.scutil, ["--get", "LocalHostName"], "Mac-mini-2\n")
        }
        await model.useGeneric("Mac mini")
        XCTAssertEqual(admin.calls.first?.steps, [[.computerName("Mac mini", localHostName: "Mac-mini")]])
        XCTAssertNil(model.errorMessage)
    }

    /// A name that doesn't stick says so; a canceled password says nothing and remembers nothing.
    func testNotKeptAndCanceled() async {
        let admin = FakeAdminRunner()
        let (model, _) = makeModel(host: nil, admin: admin)
        await model.read()
        admin.answer = .canceled
        await model.useGeneric("MacBook")
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.original)
        XCTAssertFalse(model.isChanging)

        admin.answer = .results([true])
        await model.useGeneric("MacBook")
        XCTAssertNotNil(model.errorMessage, "The fake Mac still reads the old name")
    }

    /// A dry run asks the dry-run administrator, keeps the names in memory, and writes nothing.
    func testDryRunKeepsNamesInMemory() async {
        let (model, _) = makeModel(host: nil, isDryRun: true)
        model.makeName = { _, _ in "Mac Studio" }
        await model.read()
        await model.useGeneric(model.genericName())
        await model.read()
        XCTAssertEqual(model.names?.computer, "Mac Studio")
        XCTAssertTrue(model.canRestore)
        XCTAssertNil(defaults.object(forKey: "network.originalNames"))
        await model.restore()
        XCTAssertEqual(model.names?.computer, "Jane's MacBook Pro")
    }
}
