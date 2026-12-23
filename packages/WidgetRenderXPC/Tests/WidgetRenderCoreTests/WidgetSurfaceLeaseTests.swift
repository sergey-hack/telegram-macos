import Foundation
import XCTest
@testable import WidgetRenderContract
import WidgetRenderCore

final class WidgetSurfaceLeaseTests: XCTestCase {
    private final class Backing: WidgetSurfaceBacking {
        var width = 32
        var height = 32
        var bytesPerRow = 128
        var bytesPerElement = 4
        var pixelFormat = WidgetSurfaceLayout.bgraPixelFormat
        var planeCount = 0
        var length = 4096
        var reads = 0
        var allocationSize: Int {
            reads += 1
            return length
        }
    }

    private final class WeakBacking {
        weak var value: Backing?
        init(_ value: Backing?) { self.value = value }
    }

    func testAliasKeepsOriginalSurfaceAndByteChargeUntilLastRelease() throws {
        let budget = WidgetSurfaceBudget(limit: 4096)
        var backing: Backing? = Backing()
        let weakBacking = WeakBacking(backing)
        var lease = WidgetSurfaceLease(try XCTUnwrap(backing), budget: budget)
        XCTAssertIdentical(lease?.surface, backing)
        XCTAssertEqual(backing?.reads, 1)
        backing?.width = 2
        backing?.length = 32
        var alias = lease
        backing = nil
        lease = nil
        XCTAssertNotNil(weakBacking.value)
        XCTAssertEqual(alias?.width, 32)
        XCTAssertEqual(alias?.bytes, 4096)
        XCTAssertNil(WidgetSurfaceLease(Backing(), budget: budget))
        alias = nil
        XCTAssertNil(weakBacking.value)
        XCTAssertNotNil(WidgetSurfaceLease(Backing(), budget: budget))
    }

    func testUnsupportedStorageDoesNotConsumeBudget() {
        let budget = WidgetSurfaceBudget(limit: 4096)
        let changes: [(Backing) -> Void] = [
            { $0.width = 0 }, { $0.height = Int.max }, { $0.bytesPerRow = 127 },
            { $0.bytesPerRow = Int.max }, { $0.length = 4095 }, { $0.length = Int.max },
            { $0.pixelFormat = 0 }, { $0.bytesPerElement = 1 }, { $0.planeCount = 1 }
        ]
        for change in changes {
            let surface = Backing()
            change(surface)
            XCTAssertFalse(WidgetSurfaceLease.acceptable(surface))
            XCTAssertNil(WidgetSurfaceLease(surface, budget: budget))
        }
        XCTAssertNotNil(WidgetSurfaceLease(Backing(), budget: budget))
    }

    private final class Pool: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Int: WidgetSurfaceLease<Backing>] = [:]
        let budget = WidgetSurfaceBudget(limit: 4 * 4096)

        func admit(_ index: Int) {
            guard let lease = WidgetSurfaceLease(Backing(), budget: budget) else { return }
            lock.lock()
            items[index] = lease
            lock.unlock()
        }

        func release(_ index: Int) {
            lock.lock()
            let lease = items.removeValue(forKey: index)
            lock.unlock()
            withExtendedLifetime(lease) {}
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return items.count
        }
    }

    func testCompetingAcquisitionsAndReleasesRecoverExactlyFourSlots() {
        let pool = Pool()
        for _ in 0 ..< 3 {
            DispatchQueue.concurrentPerform(iterations: 24) { pool.admit($0) }
            XCTAssertEqual(pool.count, 4)
            DispatchQueue.concurrentPerform(iterations: 24) { pool.release($0) }
            XCTAssertEqual(pool.count, 0)
        }
    }

    func testFullRetainedSurfaceBudgetDoesNotRejectByteBackedWireFrames() throws {
        let surface = Backing()
        surface.height = 8192
        surface.length = surface.height * surface.bytesPerRow
        let capacity = WidgetSurfaceLayout.maximumRetainedBytes / surface.length
        let leases = try (0 ..< capacity).map { _ in try XCTUnwrap(WidgetSurfaceLease(surface)) }
        try withExtendedLifetime(leases) {
            XCTAssertNil(WidgetSurfaceLease(surface))
            let frame = try XCTUnwrap(WidgetRenderFrame(number: 1, slot: 0, width: 32, height: 32, top: 0, scale: 1, sizes: 0,
                                                       pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(count: 4096)))
            XCTAssertEqual(WidgetRenderFrame(frame.encode()), frame)
        }
    }

    func testRejectedBackingDoesNotConsumeFrameSlotOrSequence() throws {
        var good = false
        let session = WidgetRenderHelperSession { stage, _ in
            let pixels = stage.pixelSize
            let stride = pixels.width * 4
            return (stride, Data(count: stride * pixels.height - (good ? 0 : 1)))
        }
        _ = session.handle(.setSize(width: 32, height: 32, scale: 1))
        XCTAssertNil(session.handle(.renderFrame(sizes: 0)))
        XCTAssertEqual(session.slots.count, WidgetRenderLimits.initialSlots)
        good = true
        guard case let .frame(frame)? = session.handle(.renderFrame(sizes: 0)) else { return XCTFail("expected frame") }
        XCTAssertEqual(frame.slot, 0)
        XCTAssertEqual(frame.number, 1)
        XCTAssertEqual(WidgetRenderFrame(frame.encode()), frame)
    }
}
