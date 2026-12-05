import Testing
@testable import HomerunCore

@Suite struct MemoryBudgetTests {
    /// The plan's table: memory → budget, default concurrency, Linux VM size.
    @Test(arguments: [
        (16, 10, 1, 4, 8),
        (24, 18, 2, 4, 8),
        (32, 24, 3, 4, 8),
        (64, 48, 4, 6, 12),
    ])
    func matchesThePlanTable(memory: Int, budget: Int, jobs: Int, cpus: Int, vm: Int) {
        let b = MemoryBudget(installedBytes: UInt64(memory) * gib, performanceCores: 10)
        #expect(b.budgetBytes == UInt64(budget) * gib)
        #expect(b.defaultConcurrency == jobs)
        #expect(b.defaultLinuxVM.cpus == cpus)
        #expect(b.defaultLinuxVM.memoryBytes == UInt64(vm) * gib)
    }

    @Test func cpusNeverExceedPerformanceCoresMinusTwo() {
        #expect(MemoryBudget(installedBytes: 64 * gib, performanceCores: 4).defaultLinuxVM.cpus == 2)
    }

    @Test func fitsCountsWhatIsAlreadyUsed() {
        let b = MemoryBudget(installedBytes: 16 * gib)
        #expect(b.fits(8 * gib, alreadyUsed: 0))
        #expect(!b.fits(8 * gib, alreadyUsed: 8 * gib))
        #expect(b.fits(2 * gib, alreadyUsed: 8 * gib))
    }

    @Test func aTinyMacHasNoBudget() {
        #expect(MemoryBudget(installedBytes: 4 * gib).budgetBytes == 0)
    }
}
