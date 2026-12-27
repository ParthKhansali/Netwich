import XCTest
@testable import MergeKit

final class AutoTetherTests: XCTestCase {
    func testParseDriverArgsEnablesLowOverheadFlagsWhenSupported() {
        let help = """
        --stats <ms>          statistics reporting interval, 0 disables, default 5000
        --log <level>         trace|debug|info|warn|error|off, default info
        """
        XCTAssertEqual(AutoTetherManager.parseDriverArgs(fromHelp: help), ["--stats", "0", "--log", "warn"])
    }

    func testParseDriverArgsOmitsUnsupportedFlags() {
        XCTAssertEqual(AutoTetherManager.parseDriverArgs(fromHelp: "Usage: tetherkit-cli"), [])
    }

    func testHasRNDISDeviceDetectsEmptyOutput() {
        let empty = """
        INFO  12:05:01.528 [main      ] context.cc:34  libusb initialized: 1.0.30.12037 (hotplug supported)
        No RNDIS device found.
        Check that: (1) the cable carries data and is not charge-only; (2) USB
                   tethering is enabled on the device; (3) the phone is unlocked
                   and trusts this Mac.
        """
        XCTAssertFalse(AutoTetherManager.hasRNDISDevice(inListOutput: empty))
    }

    func testHasRNDISDeviceDetectsAttachedPhone() {
        let found = """
        INFO  12:05:01.528 [main      ] context.cc:34  libusb initialized: 1.0.30.12037 (hotplug supported)
        18d1:4ee4  Google Pixel 8 (RNDIS)
        """
        XCTAssertTrue(AutoTetherManager.hasRNDISDevice(inListOutput: found))

        // Real Apple Silicon TetherKit output includes "Bus 000 Device 001", which contains "0 device".
        let busZero = """
        INFO  14:04:54.430 [main      ] context.cc:34  libusb initialized: 1.0.30.12037 (hotplug supported)
        RNDIS devices found:
          Bus 000 Device 001: 04e8:6864  control interface 0 / data interface 1  signature e0/01/03
        """
        XCTAssertTrue(AutoTetherManager.hasRNDISDevice(inListOutput: busZero))
        XCTAssertFalse(AutoTetherManager.hasRNDISDevice(inListOutput: "Found 0 devices."))
    }

    func testParseIPConfigRequiresValidIPv4AddressAndRouter() {
        let ok = AutoTetherManager.parseIPConfig(ipOutput: "192.168.42.129\n", routerOutput: "192.168.42.1\n")
        XCTAssertEqual(ok?.ip, "192.168.42.129")
        XCTAssertEqual(ok?.router, "192.168.42.1")

        XCTAssertNil(AutoTetherManager.parseIPConfig(ipOutput: "", routerOutput: "192.168.42.1"))
        XCTAssertNil(AutoTetherManager.parseIPConfig(ipOutput: "192.168.42.129", routerOutput: "not-an-ip"))
    }

    func testSudoersLineMatchesConfiguredCommands() {
        let line = AutoTetherManager.sudoersLine(cliPath: "/opt/homebrew/bin/tetherkit-cli", username: "parth")
        XCTAssertEqual(
            line,
            "parth ALL=(ALL) NOPASSWD: /opt/homebrew/bin/tetherkit-cli, /usr/sbin/ipconfig, /sbin/route, /usr/bin/killall, /sbin/ifconfig"
        )
    }
}
