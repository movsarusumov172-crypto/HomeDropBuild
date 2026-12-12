import SwiftUI

extension View {
    @ViewBuilder
    func viewerGlass(interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if interactive {
                glassEffect(.regular.interactive(), in: Capsule())
            } else {
                glassEffect(.regular, in: Capsule())
            }
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }

    @ViewBuilder
    func viewerGroup() -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) { self }
        } else {
            self
        }
    }
}

struct ViewerHeader<Actions: View>: View {
    let date: Date?
    let onBack: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Назад")
            .accessibilityIdentifier("viewer.back")
            .viewerGlass(interactive: true)
            Spacer()
            if let date {
                VStack(spacing: 1) {
                    Text(date, format: .dateTime.day().month(.wide).year())
                        .font(.subheadline.weight(.semibold))
                    Text(date, format: .dateTime.hour().minute())
                        .font(.caption)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 134, minHeight: 44)
                .padding(.horizontal, 12)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("viewer.date")
                .viewerGlass()
            }
            Spacer()
            Menu(content: actions) {
                Image(systemName: "ellipsis").font(.title3.bold())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Ещё")
            .accessibilityIdentifier("viewer.menu")
            .viewerGlass(interactive: true)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .viewerGroup()
    }
}

struct ViewerFilmstrip: View {
    let collection: ViewerCollection
    @Binding var index: Int
    @State private var dragStart: Int?
    private static let step: CGFloat = 22

    static func range(count: Int, index: Int, width: CGFloat) -> Range<Int> {
        guard count > 0, (0..<count).contains(index), width.isFinite, width > 0 else {
            return 0..<0
        }
        let radius = Int(ceil(min(width, 2048) / (2 * step)))
        return max(0, index - radius)..<min(count, index + radius + 1)
    }

    static func draggedIndex(start: Int, translation: CGFloat, count: Int) -> Int {
        guard count > 0, translation.isFinite else { return start }
        let steps = min(CGFloat(count), max(-CGFloat(count), translation / step))
        return min(count - 1, max(0, start - Int(steps.rounded())))
    }

    var body: some View {
        GeometryReader { geometry in
            let visible = Self.range(
                count: collection.count, index: index, width: geometry.size.width
            )
            ZStack {
                ForEach(visible, id: \.self) { position in
                    let selected = position == index
                    let offset = CGFloat(position - index) * Self.step
                    Button { index = position } label: {
                        ViewerPreview(item: collection[position])
                            .frame(width: selected ? 30 : 19, height: 29)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .opacity(selected ? 1 : 0.84)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Материал \(position + 1) из \(collection.count)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .offset(x: offset + CGFloat((position - index).signum()) * 14)
                }
            }
            .frame(width: geometry.size.width, height: 44)
            .clipped()
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 6)
                .onChanged { value in
                    let start = dragStart ?? index
                    dragStart = start
                    index = Self.draggedIndex(
                        start: start, translation: value.translation.width, count: collection.count
                    )
                }
                .onEnded { _ in dragStart = nil }
            )
        }
        .frame(height: 44)
    }
}

struct ViewerAdjustments: View {
    @Binding var brightness: Double
    @Binding var contrast: Double

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Только для просмотра").font(.subheadline)
                Spacer()
                Button("Сбросить") {
                    brightness = 0
                    contrast = 1
                }
            }
            HStack {
                Image(systemName: "sun.max")
                Slider(value: $brightness, in: -0.5...0.5)
                    .accessibilityLabel("Яркость")
            }
            HStack {
                Image(systemName: "circle.lefthalf.filled")
                Slider(value: $contrast, in: 0.5...1.5)
                    .accessibilityLabel("Контрастность")
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal, 26)
    }
}
