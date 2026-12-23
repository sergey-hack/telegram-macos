import Foundation

public protocol WidgetSurfaceBacking {
    var width: Int { get }
    var height: Int { get }
    var bytesPerRow: Int { get }
    var allocationSize: Int { get }
    var pixelFormat: UInt32 { get }
    var bytesPerElement: Int { get }
    var planeCount: Int { get }
}

struct WidgetSurfaceSnapshot: Equatable {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let bytes: Int

    init?(width: Int, height: Int, bytesPerRow: Int, bytes: Int) {
        guard WidgetSurfaceLayout.acceptable(width: width, height: height, stride: bytesPerRow, allocation: bytes) else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.bytes = bytes
    }

    init?<Storage: WidgetSurfaceBacking>(_ surface: Storage) {
        guard surface.pixelFormat == WidgetSurfaceLayout.bgraPixelFormat, surface.bytesPerElement == 4, surface.planeCount == 0 else { return nil }
        self.init(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bytes: surface.allocationSize)
    }
}

final class WidgetSurfaceBudget {
    static let shared = WidgetSurfaceBudget(limit: WidgetSurfaceLayout.maximumRetainedBytes)
    private let lock = NSLock()
    private let limit: Int
    private var retained = 0

    init(limit: Int) {
        precondition(limit >= 0)
        self.limit = limit
    }

    fileprivate func acquire(_ bytes: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard bytes > 0, bytes <= limit - retained else { return false }
        retained += bytes
        return true
    }

    fileprivate func release(_ bytes: Int) {
        lock.lock()
        retained -= bytes
        lock.unlock()
    }
}

public final class WidgetSurfaceLease<Storage: WidgetSurfaceBacking> {
    public let surface: Storage
    private let layout: WidgetSurfaceSnapshot
    private let budget: WidgetSurfaceBudget
    public var width: Int { layout.width }
    public var height: Int { layout.height }
    public var bytesPerRow: Int { layout.bytesPerRow }
    public var bytes: Int { layout.bytes }

    public static func acceptable(_ surface: Storage) -> Bool { WidgetSurfaceSnapshot(surface) != nil }

    public convenience init?(_ surface: Storage) { self.init(surface, budget: .shared) }

    init?(_ surface: Storage, budget: WidgetSurfaceBudget) {
        guard let layout = WidgetSurfaceSnapshot(surface), budget.acquire(layout.bytes) else { return nil }
        self.surface = surface
        self.layout = layout
        self.budget = budget
    }

    deinit { budget.release(layout.bytes) }
}
