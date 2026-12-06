import SwiftUI
import AudiobookCore

/// Raw view of line extraction: the main tool for debugging chapter detection.
/// Pages are numbered from 1 (PDF page), line numbers are `LineRecord.lineIndex` (from 0).
struct PagesTab: View {
    private struct LineID: Hashable {
        let page: Int
        let line: Int
    }

    private struct Row: Identifiable {
        let record: LineRecord
        var id: Int { record.lineIndex }
    }

    private struct Match: Identifiable {
        let record: LineRecord
        var id: LineID { LineID(page: record.pageIndex, line: record.lineIndex) }
    }

    private static let matchLimit = 500

    let document: ExtractedDocument
    /// A line to open on (set by the Chapters tab); cleared once applied.
    @Binding var jumpTo: TextPosition?
    @State private var selectedPage: Int?
    @State private var selectedLine: Int?
    @State private var filter = ""
    @State private var selectedMatch: LineID?
    /// Line to scroll to once its page is shown.
    @State private var scrollTarget: Int?

    private var currentPage: PageText? {
        document.pages.first { $0.pageIndex == selectedPage } ?? document.pages.first
    }

    private var query: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Match] {
        guard !query.isEmpty else { return [] }
        return document.pages.flatMap(\.lines)
            .filter { $0.text.localizedStandardContains(query) }
            .map(Match.init)
    }

    private func isLikelyHeading(_ line: LineRecord) -> Bool {
        line.isBold || line.fontSize > document.bodyFontSize * 1.2
    }

    private func applyJump() {
        guard let target = jumpTo else { return }
        selectedPage = target.pageIndex
        selectedLine = target.lineIndex
        scrollTarget = target.lineIndex
        jumpTo = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search text on all pages", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 360)
                if !filter.isEmpty {
                    Button("Clear") { filter = "" }
                }
                Spacer()
                Text("Body \(document.bodyFontSize.formatted()) pt · highlighted: bold or > \((document.bodyFontSize * 1.2).formatted(.number.precision(.fractionLength(0...1)))) pt")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
            Divider()
            HSplitView {
                sidebar
                    .frame(minWidth: 180, idealWidth: query.isEmpty ? 180 : 280, maxWidth: 420)
                lineTable
                    .frame(minWidth: 420, maxWidth: .infinity)
                    .layoutPriority(1)
            }
        }
        .onAppear(perform: applyJump)
    }

    // MARK: - Sidebar: pages, or search results while filtering

    @ViewBuilder private var sidebar: some View {
        if query.isEmpty {
            ScrollViewReader { proxy in
                List(document.pages, id: \.pageIndex, selection: pageSelection) { page in
                    HStack {
                        Text("Page \(page.pageIndex + 1)")
                        Spacer()
                        if page.lines.contains(where: isLikelyHeading) {
                            Image(systemName: "textformat.size").foregroundStyle(.orange)
                                .help("Has likely headings")
                        }
                        Text("\(page.lines.count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .tag(page.pageIndex)
                }
                .onAppear { if let selectedPage { proxy.scrollTo(selectedPage, anchor: .center) } }
            }
        } else {
            let found = matches
            VStack(alignment: .leading, spacing: 0) {
                Text(found.count > Self.matchLimit
                     ? "\(found.count) matches, first \(Self.matchLimit) shown"
                     : "\(found.count) matches")
                    .font(.caption).foregroundStyle(.secondary).padding(8)
                List(Array(found.prefix(Self.matchLimit)), selection: $selectedMatch) { match in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page \(match.record.pageIndex + 1), line \(match.record.lineIndex)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(match.record.text)
                            .lineLimit(2)
                            .fontWeight(isLikelyHeading(match.record) ? .semibold : .regular)
                    }
                    .tag(match.id)
                }
                .onChange(of: selectedMatch) { _, target in
                    guard let target else { return }
                    selectedPage = target.page
                    selectedLine = target.line
                    scrollTarget = target.line
                }
            }
        }
    }

    private var pageSelection: Binding<Int?> {
        Binding(get: { currentPage?.pageIndex },
                set: { newValue in
                    guard let newValue, newValue != selectedPage else { return }
                    selectedPage = newValue
                    selectedLine = nil
                })
    }

    // MARK: - Lines of the current page

    @ViewBuilder private var lineTable: some View {
        if let page = currentPage {
            VStack(spacing: 0) {
                Text("Page \(page.pageIndex + 1) of \(document.pages.count) · pageIndex \(page.pageIndex) · \(Int(page.width)) × \(Int(page.height)) pt")
                    .font(.headline)
                    .padding(8)
                ScrollViewReader { proxy in
                    Table(page.lines.map(Row.init), selection: $selectedLine) {
                        TableColumn("Line") { row in
                            cell("\(row.record.lineIndex)", row.record)
                        }
                        .width(40)
                        TableColumn("Text") { row in
                            cell(row.record.text, row.record).help(row.record.text)
                        }
                        TableColumn("Size") { row in
                            cell(row.record.fontSize.formatted(.number.precision(.fractionLength(1))), row.record)
                        }
                        .width(45)
                        TableColumn("Bold") { row in
                            cell(row.record.isBold ? "yes" : "", row.record)
                        }
                        .width(35)
                        TableColumn("y") { row in
                            cell(row.record.bounds.map { Double($0.minY).formatted(.number.precision(.fractionLength(1))) } ?? "–",
                                 row.record)
                        }
                        .width(55)
                    }
                    .id(page.pageIndex)
                    .task(id: scrollTarget.map { LineID(page: page.pageIndex, line: $0) }) {
                        guard let target = scrollTarget else { return }
                        // Give a freshly created table one layout pass before scrolling.
                        try? await Task.sleep(for: .milliseconds(100))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(target, anchor: .center)
                        scrollTarget = nil
                    }
                }
                if let line = page.lines.first(where: { $0.lineIndex == selectedLine }) {
                    Divider()
                    inspector(line)
                }
            }
        } else {
            ContentUnavailableView("No pages", systemImage: "doc")
        }
    }

    private func cell(_ text: String, _ line: LineRecord) -> some View {
        let heading = isLikelyHeading(line)
        return Text(text)
            .lineLimit(1)
            .monospacedDigit()
            .fontWeight(heading ? .bold : .regular)
            .foregroundStyle(heading ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
    }

    private func inspector(_ line: LineRecord) -> some View {
        var facts = ["font \(line.fontName ?? "unknown")",
                     "range \(line.rangeLocation)+\(line.rangeLength)"]
        if let b = line.bounds {
            facts.append("x \(Int(b.minX)), y \(Int(b.minY)), w \(Int(b.width)), h \(Int(b.height))")
        }
        if !line.removedFootnoteMarkers.isEmpty {
            facts.append("removed footnotes \(line.removedFootnoteMarkers.joined(separator: ", "))")
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(line.text)
            if line.rawText != line.text {
                Text("raw: \(line.rawText)").foregroundStyle(.secondary)
            }
            Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
    }
}
