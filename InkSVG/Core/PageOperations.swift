import CoreGraphics
import Foundation

enum PageOperations {
    static func ownerPageIndex(for element: CanvasElement, in layout: PageLayout) -> Int {
        layout.nearestPageIndex(forWorldY: element.bounds.midY)
    }

    static func elements(onPage pageIndex: Int, in document: NoteDocument) -> [CanvasElement] {
        guard document.pageLayout.isPaged else { return document.elements }
        return document.elements.filter { ownerPageIndex(for: $0, in: document.pageLayout) == pageIndex }
    }

    static func appendPage(to doc: NoteDocument) -> NoteDocument {
        guard doc.pageLayout.isPaged else { return doc }
        var next = doc
        next.pageLayout.pageCount += 1
        return next
    }

    static func insertBlankPage(at index: Int, in doc: NoteDocument) -> NoteDocument {
        guard doc.pageLayout.isPaged else { return doc }
        let layout = doc.pageLayout
        let clampedIndex = min(max(0, index), layout.pageCount)
        let dy = layout.stride

        var next = doc
        next.elements = doc.elements.map { el in
            let owner = ownerPageIndex(for: el, in: layout)
            return owner >= clampedIndex ? el.translated(dx: 0, dy: dy) : el
        }
        next.pageLayout.pageCount += 1
        return next
    }

    static func duplicatePage(at index: Int, in doc: NoteDocument) -> NoteDocument {
        guard doc.pageLayout.isPaged else { return doc }
        let layout = doc.pageLayout
        guard index >= 0, index < layout.pageCount else { return doc }
        let dy = layout.stride

        var nextElements: [CanvasElement] = []
        nextElements.reserveCapacity(doc.elements.count + 16)
        var duplicates: [CanvasElement] = []

        for el in doc.elements {
            let owner = ownerPageIndex(for: el, in: layout)
            if owner > index {
                nextElements.append(el.translated(dx: 0, dy: dy))
            } else {
                nextElements.append(el)
                if owner == index {
                    duplicates.append(el.clonedWithNewID().translated(dx: 0, dy: dy))
                }
            }
        }
        nextElements.append(contentsOf: duplicates)

        var next = doc
        next.elements = nextElements
        next.pageLayout.pageCount += 1
        return next
    }

    static func deletePage(at index: Int, in doc: NoteDocument) -> NoteDocument {
        guard doc.pageLayout.isPaged else { return doc }
        let layout = doc.pageLayout
        guard layout.pageCount > 1, index >= 0, index < layout.pageCount else { return doc }
        let dy = -layout.stride

        var next = doc
        next.elements = doc.elements.compactMap { el in
            let owner = ownerPageIndex(for: el, in: layout)
            if owner == index {
                return nil
            }
            if owner > index {
                return el.translated(dx: 0, dy: dy)
            }
            return el
        }
        next.pageLayout.pageCount -= 1
        return next
    }

    static func movePage(from source: Int, to destination: Int, in doc: NoteDocument) -> NoteDocument {
        guard doc.pageLayout.isPaged else { return doc }
        let layout = doc.pageLayout
        let count = layout.pageCount
        guard source >= 0, source < count, destination >= 0, destination < count, source != destination else {
            return doc
        }

        var order = Array(0..<count)
        let moved = order.remove(at: source)
        order.insert(moved, at: destination)

        var newIndexByOld = Array(repeating: 0, count: count)
        for (newIdx, oldIdx) in order.enumerated() {
            newIndexByOld[oldIdx] = newIdx
        }

        let stride = layout.stride
        var next = doc
        next.elements = doc.elements.map { el in
            let oldIdx = ownerPageIndex(for: el, in: layout)
            let newIdx = newIndexByOld[oldIdx]
            let deltaPages = newIdx - oldIdx
            guard deltaPages != 0 else { return el }
            return el.translated(dx: 0, dy: CGFloat(deltaPages) * stride)
        }
        return next
    }

    static func changeLayout(of doc: NoteDocument, to target: PageLayout) -> NoteDocument {
        let oldLayout = doc.pageLayout
        if !oldLayout.isPaged && !target.isPaged {
            return doc
        }

        if oldLayout.isPaged && !target.isPaged {
            var next = doc
            next.pageLayout = .infinite
            return next
        }

        if !oldLayout.isPaged && target.isPaged {
            var next = doc
            var adjustedLayout = target
            if let bbox = Geometry.mergeBounds(doc.elements) {
                let dx = bbox.minX < 0 ? (40 - bbox.minX) : 0
                let dy = bbox.minY < 0 ? (40 - bbox.minY) : 0
                if dx != 0 || dy != 0 {
                    next.elements = doc.elements.map { $0.translated(dx: dx, dy: dy) }
                }
                let maxY = bbox.maxY + dy
                let neededPages = Int(ceil((maxY + 40) / max(1, adjustedLayout.stride)))
                adjustedLayout.pageCount = max(1, min(50, neededPages))
            } else {
                adjustedLayout.pageCount = max(1, target.pageCount)
            }
            next.pageLayout = adjustedLayout
            return next
        }

        // Paged -> Paged: preserve pageCount and anchor each element to its page's new origin Y
        var nextLayout = target
        nextLayout.pageCount = max(1, oldLayout.pageCount)
        var next = doc
        next.elements = doc.elements.map { el in
            let owner = ownerPageIndex(for: el, in: oldLayout)
            let dy = nextLayout.pageOriginY(for: owner) - oldLayout.pageOriginY(for: owner)
            return abs(dy) > 0.01 ? el.translated(dx: 0, dy: dy) : el
        }
        next.pageLayout = nextLayout
        return next
    }
}
