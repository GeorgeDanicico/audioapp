import Foundation

extension RenderQueue {
    /// The book's saved render plan (`Books/<id>/render/plan.json`), read straight from disk; nil when the book
    /// was never queued or the file cannot be read. Read-only: it does not touch the queue. Also returns the plan
    /// of a book whose render was stopped (the plan stays saved with its `cancelled` flag set).
    public nonisolated static func savedPlan(booksDirectory: URL, bookID: UUID) -> BookRenderPlan? {
        RenderStore(booksDirectory: booksDirectory).loadPlan(bookID)?.plan
    }
}
