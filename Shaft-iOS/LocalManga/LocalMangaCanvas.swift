import SwiftUI

/// Uses the full-screen reader's zoom and long-image scrolling. The selection
/// lives inside the zoomed canvas, so it always maps to the same image pixels.
struct LocalMangaCanvas: UIViewRepresentable {
    let image: CGImage
    let translation: [LocalMangaText]
    let isSelecting: Bool
    let onSelection: (CGRect) -> Void
    let turnPage: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomImageScrollViewImpl {
        let canvas = LocalMangaCanvasView(image: image)
        let scroll = ZoomImageScrollViewImpl(content: canvas)
        context.coordinator.canvas = canvas
        context.coordinator.scroll = scroll
        for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swipe(_:)))
            swipe.direction = direction
            swipe.delegate = context.coordinator
            scroll.addGestureRecognizer(swipe)
            scroll.panGestureRecognizer.require(toFail: swipe)
        }
        return scroll
    }

    func updateUIView(_ scroll: ZoomImageScrollViewImpl, context: Context) {
        guard let canvas = context.coordinator.canvas else { return }
        scroll.isScrollEnabled = !isSelecting
        scroll.pinchGestureRecognizer?.isEnabled = !isSelecting
        canvas.selectionGesture.isEnabled = isSelecting
        canvas.onSelection = onSelection
        canvas.translation = translation
        context.coordinator.turnPage = turnPage
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        fileprivate weak var canvas: LocalMangaCanvasView?
        weak var scroll: ZoomImageScrollViewImpl?
        var turnPage: ((Int) -> Void)?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scroll else { return false }
            return scroll.isScrollEnabled && scroll.contentSize.width <= scroll.bounds.width + 1
        }

        @objc func swipe(_ gesture: UISwipeGestureRecognizer) {
            turnPage?(gesture.direction == .left ? 1 : -1)
        }
    }
}

private final class LocalMangaCanvasView: UIView {
    let image: CGImage
    var onSelection: ((CGRect) -> Void)?
    var translation: [LocalMangaText] = [] {
        didSet { if translation != oldValue { setNeedsDisplay() } }
    }
    private var start: CGPoint?
    private var selection: CGRect?
    private let outline = CAShapeLayer()
    private(set) lazy var selectionGesture = UIPanGestureRecognizer(target: self, action: #selector(selectRegion(_:)))

    init(image: CGImage) {
        self.image = image
        super.init(frame: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        backgroundColor = .clear
        isOpaque = false
        contentScaleFactor = 1
        outline.strokeColor = UIColor.systemBlue.cgColor
        outline.fillColor = UIColor.systemBlue.withAlphaComponent(0.16).cgColor
        outline.lineDashPattern = [8, 5]
        layer.addSublayer(outline)
        selectionGesture.maximumNumberOfTouches = 1
        selectionGesture.isEnabled = false
        addGestureRecognizer(selectionGesture)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ rect: CGRect) {
        UIImage(cgImage: image).draw(in: bounds)
        LocalMangaDrawing.draw(translation, size: bounds.size)
    }

    @objc private func selectRegion(_ recognizer: UIPanGestureRecognizer) {
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            let translation = recognizer.translation(in: self)
            start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        case .changed, .ended:
            if let start {
                let box = CGRect(x: min(start.x, location.x), y: min(start.y, location.y),
                                 width: abs(start.x - location.x), height: abs(start.y - location.y))
                    .intersection(bounds)
                selection = box.isNull ? nil : box
            }
            if recognizer.state == .ended {
                let region = selection.map {
                    CGRect(x: $0.minX / bounds.width, y: $0.minY / bounds.height,
                           width: $0.width / bounds.width, height: $0.height / bounds.height)
                }
                clearSelection()
                if let region { onSelection?(region) }
            }
        case .cancelled, .failed:
            clearSelection()
        default:
            break
        }
        let zoom = convert(CGRect(x: 0, y: 0, width: 100, height: 100), to: nil).width / 100
        outline.lineWidth = 2 / max(zoom, 0.01)
        outline.path = selection.map { UIBezierPath(rect: $0).cgPath }
    }

    private func clearSelection() {
        start = nil
        selection = nil
    }
}
