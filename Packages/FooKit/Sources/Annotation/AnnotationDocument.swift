import AppKit
import CaptureEngine
import FooCore
import Observation

/// An image with annotations and its undo history.
@Observable
public final class AnnotationDocument {
    struct State: Equatable {
        var annotations: [Annotation] = []
        /// In points of the image. Nil for the whole image.
        var crop: CGRect?
    }

    /// Changes while the selection on screen is adjusted.
    public var image: CapturedImage
    public var tool: AnnotationTool? {
        didSet { if tool != oldValue { selectedID = nil } }
    }

    private(set) var state = State()
    var selectedID: Annotation.ID?
    private var undoStates: [State] = []
    private var redoStates: [State] = []

    public init(image: CapturedImage, tool: AnnotationTool? = nil) {
        self.image = image
        self.tool = tool
    }

    public var annotations: [Annotation] {
        state.annotations
    }

    public var hasChanges: Bool {
        state != State()
    }

    public var canUndo: Bool {
        !undoStates.isEmpty
    }

    public var canRedo: Bool {
        !redoStates.isEmpty
    }

    var imageBounds: CGRect {
        CGRect(origin: .zero, size: image.size)
    }

    var visibleRect: CGRect {
        state.crop ?? imageBounds
    }

    var selected: Annotation? {
        state.annotations.first { $0.id == selectedID }
    }

    /// The image as it will be saved.
    public func render() -> CapturedImage {
        AnnotationRenderer.render(image, annotations: state.annotations, crop: state.crop)
    }

    // MARK: Changes

    /// Makes a change that can be undone.
    func change(_ body: (inout State) -> Void) {
        var next = state
        body(&next)
        commit(next, from: state)
    }

    /// Shows a change while the mouse is down, without an undo step.
    func preview(_ body: (inout State) -> Void) {
        body(&state)
    }

    /// Ends a series of previews. `original` is the state before the first one.
    func commitPreview(from original: State) {
        commit(state, from: original)
    }

    private func commit(_ next: State, from original: State) {
        state = next
        guard next != original else { return }
        undoStates.append(original)
        redoStates = []
    }

    public func undo() {
        guard let previous = undoStates.popLast() else { return }
        redoStates.append(state)
        state = previous
        dropStaleSelection()
    }

    public func redo() {
        guard let next = redoStates.popLast() else { return }
        undoStates.append(state)
        state = next
        dropStaleSelection()
    }

    private func dropStaleSelection() {
        if selected == nil { selectedID = nil }
    }

    func deleteSelected() {
        guard let selectedID else { return }
        change { $0.annotations.removeAll { $0.id == selectedID } }
        self.selectedID = nil
    }

    // MARK: Style

    /// The style of the selected annotation, otherwise the one for new annotations.
    public var style: AnnotationStyle {
        get {
            let settings = SettingsStore.shared
            return selected?.style ?? AnnotationStyle(
                color: settings[.annotationColor],
                size: settings[.annotationSize],
            )
        }
        set {
            SettingsStore.shared[.annotationColor] = newValue.color
            SettingsStore.shared[.annotationSize] = newValue.size
            guard let selectedID else { return }
            change { state in
                guard let index = state.annotations.firstIndex(where: { $0.id == selectedID }) else { return }
                state.annotations[index].style = newValue
            }
        }
    }

    var nextNumber: Int {
        let numbers = state.annotations.compactMap { annotation -> Int? in
            if case let .counter(number, _) = annotation.shape { number } else { nil }
        }
        return (numbers.max() ?? 0) + 1
    }
}

public extension SettingKey where Value == AnnotationStyle.Color {
    static var annotationColor: Self {
        .init("annotation.color", default: .red)
    }
}

public extension SettingKey where Value == AnnotationStyle.Size {
    static var annotationSize: Self {
        .init("annotation.size", default: .medium)
    }
}
