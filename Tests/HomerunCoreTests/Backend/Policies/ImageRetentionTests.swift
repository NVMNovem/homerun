import Foundation
import Testing
@testable import HomerunCore

@Suite struct ImageRetentionTests {
    @Test func keepsEachEnvironmentsCurrentAndPreviousImage() {
        let envs = [
            RunnerEnvironment(name: "default", rootfs: "/i/default-3.ext4", previousRootfs: "/i/default-2.ext4"),
            RunnerEnvironment(name: "lean", rootfs: "", isDefault: false),
        ]
        let files = ["/i/default-1.ext4", "/i/default-2.ext4", "/i/default-3.ext4", "/i/old-1.ext4"]
        #expect(ImageRetention.removable(files: files, environments: envs) == ["/i/default-1.ext4", "/i/old-1.ext4"])
    }
}
