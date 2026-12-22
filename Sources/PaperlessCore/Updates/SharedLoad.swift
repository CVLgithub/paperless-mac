import Foundation

/// One running request for everybody who needs the same data at the same time. After
/// `invalidate()` an answer from before is not handed out any more: whoever still waits gets the
/// one of a new request. Use it from one thread only.
public final class SharedLoad<Value> {
    public typealias Request = (_ finish: @escaping (Value) -> Void) -> Void

    private let running = RequestBundler<Int, Value>()
    private var version = 0

    public init() {}

    /// Call when the data has changed.
    public func invalidate() {
        version += 1
    }

    /// `request` only starts if none is running that still counts.
    public func get(_ request: @escaping Request, completion: @escaping (Value) -> Void) {
        let asked = version
        let isFirst = running.join(asked) { value in
            // The former request is over, so this one joins the others or starts anew.
            if self.version == asked { completion(value) } else { self.get(request, completion: completion) }
        }
        guard isFirst else { return }
        request { self.running.finish(asked, with: $0) }
    }
}
