import Foundation

/// Bridges async AVFoundation APIs into the synchronous, checkpointed job steps (which run off the main thread).
final class ResultBox<T>: @unchecked Sendable { var value: Result<T, Error>? }

func blocking<T>(_ op: @escaping @Sendable () async throws -> T) throws -> T {
    precondition(!Thread.isMainThread, "blocking() must not run on the main thread")
    let sem = DispatchSemaphore(value: 0)
    let box = ResultBox<T>()
    Task.detached { do { box.value = .success(try await op()) } catch { box.value = .failure(error) }; sem.signal() }
    sem.wait()
    return try box.value!.get()
}

struct MediaError: Error, CustomStringConvertible { let description: String }
