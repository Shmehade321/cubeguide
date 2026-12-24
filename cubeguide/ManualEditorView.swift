import CubeCore
import CubeScan
import CubeSession
import SwiftUI

struct CenterAssignmentView: View {
  @State private var assignments: [CubeColor?]
  @State private var selectedFace: Face?
  let confirm: (CenterPalette) -> Void

  init(initial: CenterPalette?, confirm: @escaping (CenterPalette) -> Void) {
    _assignments = State(
      initialValue: initial?.colors.map(Optional.some) ?? Array(repeating: nil, count: 6))
    self.confirm = confirm
  }

  private var palette: CenterPalette? { try? CenterPalette(assignments.compactMap { $0 }) }

  var body: some View {
    ScreenScaffold {
      VStack(alignment: .leading, spacing: 8) {
        Text("Assign center colors")
          .font(.title2.bold())
          .accessibilityAddTraits(.isHeader)
        Text(
          "Choose a front face and hold an adjacent face on top. Match each face's fixed center color, or apply the standard Western layout."
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        Button {
          assignments = CenterPalette.standardWestern.colors.map(Optional.some)
        } label: {
          Label("Use standard Western colors", systemImage: "wand.and.stars")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("centers.westernPreset")
      }
      .card()

      VStack(spacing: 0) {
        ForEach(Face.allCases, id: \.rawValue) { face in
          let assigned = assignments[Int(face.rawValue)]
          Button {
            selectedFace = face
          } label: {
            HStack(spacing: 12) {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(assigned?.swatch ?? Color.appSurfaceSubtle)
                .overlay(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.22), lineWidth: 1)
                )
                .overlay {
                  if let assigned {
                    Text(String(assigned.title.prefix(1)))
                      .font(.caption.bold())
                      .foregroundStyle(assigned.labelForeground)
                  }
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 1) {
                Text(face.title).foregroundStyle(.primary).fontWeight(.medium)
                Text("Top edge: \(face.topNeighbor.title)")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Text(assigned?.title ?? "Choose color")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(assigned == nil ? Color.accentColor : Color.secondary)
              Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(face.title) center, \(assigned?.title ?? "not assigned")")
          .accessibilityIdentifier("center.\(face.code)")
          if face != Face.allCases.last {
            Divider().padding(.leading, 42)
          }
        }
      }
      .card()

      CTAButton("Confirm centers", symbol: "checkmark", identifier: "centers.confirm", kind: .primary) {
        if let palette { confirm(palette) }
      }
      .disabled(palette == nil)

      if assignments.compactMap({ $0 }).count == 6 && palette == nil {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Color.appWarning)
            .accessibilityHidden(true)
          Text("Use six different center colors.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }
    }
    .confirmationDialog(
      "Choose center color",
      isPresented: Binding(get: { selectedFace != nil }, set: { if !$0 { selectedFace = nil } }),
      titleVisibility: .visible
    ) {
      ForEach(CubeColor.allCases, id: \.rawValue) { color in
        Button(color.title) {
          if let face = selectedFace { assignments[Int(face.rawValue)] = color }
          selectedFace = nil
        }
      }
      Button("Cancel", role: .cancel) { selectedFace = nil }
    }
  }
}

struct ManualEditorView: View {
  let draft: ManualDraft
  let showColorLabels: Bool
  let saving: Bool
  let reviewCells: Set<Int>
  var hapticsEnabled: Bool = true
  let validate: () -> Void
  let edit: (DraftEdit) -> Void

  @State private var activeFace: Face = .up
  @State private var activeBrush: CubeColor? = .white
  @State private var brushInitialized = false
  @State private var changingCenters = false

  private static let faceOrder: [Face] = [.up, .front, .right, .back, .left, .down]

  private var colorCounts: [CubeColor: Int] {
    var counts: [CubeColor: Int] = Dictionary(uniqueKeysWithValues: CubeColor.allCases.map { ($0, 0) })
    for cell in draft.cells {
      if let color = cell { counts[color, default: 0] += 1 }
    }
    return counts
  }

  var body: some View {
    ScreenScaffold {
      previewSummaryCard
      if !reviewCells.isEmpty {
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: "exclamationmark.circle.fill")
            .foregroundStyle(Color.appWarning)
            .accessibilityHidden(true)
          Text(
            "Marked stickers relate to the current check. They are not necessarily wrong; compare all faces for missing or extra colors."
          )
          .font(.footnote)
          .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("editor.reviewLegend")
        .card()
      }
      faceSwitcherBar
      activeFacePad
      brushPaletteCard
      CTAButton(
        "Validate", symbol: "checkmark.shield.fill", identifier: "editor.validate", kind: .primary,
        action: validate
      )
      .disabled(saving || draft.missingCount != 0)
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          ForEach(Face.allCases, id: \.rawValue) { face in
            Button(face.title) { activeFace = face }
              .accessibilityIdentifier("focus.\(face.code)")
          }
        } label: {
          Label("Choose face", systemImage: "square.grid.3x3")
        }
        .accessibilityIdentifier("editor.faceMenu")
      }
    }
    .sheet(isPresented: $changingCenters) {
      NavigationStack {
        CenterAssignmentView(initial: draft.palette) {
          edit(.centers($0))
          changingCenters = false
        }
        .navigationTitle("Center colors")
        .toolbar { Button("Cancel") { changingCenters = false } }
      }
    }
    .onAppear {
      if !brushInitialized, let first = draft.palette.colors.first {
        activeBrush = first
        brushInitialized = true
      }
    }
  }

  private var previewSummaryCard: some View {
    HStack(spacing: 14) {
      CubeSceneView(
        draft: draft, pose: .identity, showColorLabels: showColorLabels, interactive: false
      )
      .frame(width: 124, height: 108)
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 6) {
        Text("\(draft.missingCount) stickers left")
          .font(.headline.weight(.bold))
        Text("Pick a brush below and tap squares on each face to paint.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
          NavigationLink {
            CubePreviewScreen(draft: draft, showColorLabels: showColorLabels)
          } label: {
            Label("View in 3D", systemImage: "cube")
              .font(.caption.weight(.semibold))
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .accessibilityIdentifier("editor.preview3D")
          .disabled(saving)

          Button("Centers") { changingCenters = true }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(saving)
            .accessibilityIdentifier("editor.changeCenters")
        }
      }
      Spacer(minLength: 0)
    }
    .card()
  }

  private var faceSwitcherBar: some View {
    HStack(spacing: 6) {
      ForEach(Self.faceOrder, id: \.rawValue) { face in
        let isSelected = activeFace == face
        let base = Int(face.rawValue) * 9
        let missing = (0..<9).filter { draft.cells[base + $0] == nil }.count
        let flagged = (0..<9).contains { reviewCells.contains(base + $0) }
        Button {
          activeFace = face
          HapticFeedback.selection(enabled: hapticsEnabled)
        } label: {
          VStack(spacing: 3) {
            Text(face.code)
              .font(.subheadline.weight(.bold))
            Text(face.shortTitle)
              .font(.system(size: 10, weight: .medium))
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, minHeight: 46)
          .foregroundStyle(isSelected ? Color.appAccentInk : Color.primary)
          .background(
            isSelected ? Color.accentColor : Color.appSurface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .stroke(isSelected ? Color.clear : Color.appBorder, lineWidth: 1)
          )
          .overlay(alignment: .topTrailing) {
            if flagged {
              Circle().fill(Color.appWarning).frame(width: 8, height: 8).padding(4)
            } else if missing > 0 {
              Circle()
                .fill(isSelected ? Color.appAccentInk.opacity(0.85) : Color.accentColor)
                .frame(width: 6, height: 6)
                .padding(5)
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          "\(face.title) face, \(missing == 0 ? "complete" : "\(missing) empty")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("editor.face.\(face.code)")
      }
    }
  }

  private var activeFacePad: some View {
    VStack(spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(activeFace.title) face").font(.headline.weight(.bold))
          Text("Top edge toward \(activeFace.topNeighbor.title)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          edit(.rotate(activeFace, .clockwise))
          HapticFeedback.selection(enabled: hapticsEnabled)
        } label: {
          Label("Rotate 90°", systemImage: "rotate.right")
            .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(saving)
        .accessibilityLabel("Rotate \(activeFace.title) colors clockwise")
        .accessibilityIdentifier("rotate.\(activeFace.code)")
      }

      Grid(horizontalSpacing: 8, verticalSpacing: 8) {
        ForEach(0..<3, id: \.self) { row in
          GridRow {
            ForEach(0..<3, id: \.self) { column in
              stickerTile(face: activeFace, row: row, column: column)
            }
          }
        }
      }
      .frame(maxWidth: 246)
    }
    .frame(maxWidth: .infinity)
    .card()
  }

  private func stickerTile(face: Face, row: Int, column: Int) -> some View {
    let index = Int(face.rawValue) * 9 + row * 3 + column
    let color = draft.cells[index]
    let isCenter = row == 1 && column == 1
    let isReview = reviewCells.contains(index)

    return Button {
      if isCenter {
        changingCenters = true
      } else {
        HapticFeedback.selection(enabled: hapticsEnabled)
        edit(.sticker(face: face, row: row, column: column, color: activeBrush))
      }
    } label: {
      ZStack {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(color?.swatch ?? Color.appSurfaceSubtle)
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(
            isReview ? Color.appWarning : Color.primary.opacity(color == nil ? 0.22 : 0.16),
            style: StrokeStyle(
              lineWidth: isReview ? 3 : 1.2,
              dash: color == nil && !isReview ? [5, 3] : []))
        VStack(spacing: 2) {
          Text(color.map { showColorLabels ? String($0.title.prefix(1)) : "" } ?? "+")
            .font(.title3.weight(.bold))
            .foregroundStyle(color?.labelForeground ?? Color.secondary)
          if isCenter {
            Text("CENTER")
              .font(.system(size: 8, weight: .bold))
              .foregroundStyle((color?.labelForeground ?? Color.secondary).opacity(0.8))
          }
        }
      }
      .aspectRatio(1, contentMode: .fit)
      .frame(minWidth: 56, minHeight: 56)
      .overlay(alignment: .topTrailing) {
        if isReview {
          Image(systemName: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(Color.appWarningInk, Color.appWarning)
            .padding(4)
            .accessibilityHidden(true)
        }
      }
    }
    .buttonStyle(.plain)
    .disabled(saving)
    .accessibilityLabel(
      "\(face.title), row \(row + 1), column \(column + 1), \(color?.title ?? "Empty")\(isCenter ? ", center" : "")"
    )
    .accessibilityIdentifier("cell.\(face.code).\(row).\(column)")
    .accessibilityValue(isReview ? "Review this sticker" : "")
  }

  private var brushPaletteCard: some View {
    let counts = colorCounts
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Brush: \(activeBrush?.title ?? "Clear")")
          .font(.subheadline.weight(.semibold))
        Spacer()
        Text("Goal: 9 per color")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      HStack(spacing: 6) {
        ForEach(CubeColor.allCases, id: \.rawValue) { color in
          let count = counts[color, default: 0]
          let selected = activeBrush == color
          Button {
            activeBrush = color
            HapticFeedback.selection(enabled: hapticsEnabled)
          } label: {
            VStack(spacing: 3) {
              Text(String(color.title.prefix(1)))
                .font(.caption.weight(.bold))
              Text("\(count)/9")
                .font(.caption2.weight(.semibold))
                .minimumScaleFactor(0.75)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                  count > 9
                    ? Color.red
                    : (count == 9 ? Color.black.opacity(0.22) : Color.clear),
                  in: Capsule()
                )
                .foregroundStyle(count > 9 ? Color.white : color.labelForeground)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(color.labelForeground)
            .background(color.swatch, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                  selected ? Color.accentColor : Color.primary.opacity(0.18),
                  lineWidth: selected ? 3 : 1)
            )
            .scaleEffect(selected ? 1.04 : 1.0)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(color.title) brush, \(count) of 9 used")
          .accessibilityAddTraits(selected ? .isSelected : [])
          .accessibilityIdentifier("brush.\(color.rawValue)")
        }

        Button {
          activeBrush = nil
          HapticFeedback.selection(enabled: hapticsEnabled)
        } label: {
          VStack(spacing: 3) {
            Image(systemName: "eraser.fill")
              .font(.caption.weight(.semibold))
            Text("Clear")
              .font(.caption2.weight(.semibold))
              .minimumScaleFactor(0.75)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, minHeight: 50)
          .foregroundStyle(activeBrush == nil ? Color.appAccentInk : Color.primary)
          .background(
            activeBrush == nil ? Color.accentColor : Color.appSurfaceSubtle,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .stroke(Color.appBorder, lineWidth: 1)
          )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear sticker brush")
        .accessibilityAddTraits(activeBrush == nil ? .isSelected : [])
        .accessibilityIdentifier("brush.clear")
      }
    }
    .card()
  }
}

extension Face {
  var title: String { ["Up", "Right", "Front", "Down", "Left", "Back"][Int(rawValue)] }
  var shortTitle: String { ["Top", "Right", "Front", "Down", "Left", "Back"][Int(rawValue)] }
  var code: String { ["U", "R", "F", "D", "L", "B"][Int(rawValue)] }
  var topNeighbor: Face { [.back, .up, .up, .front, .up, .up][Int(rawValue)] }
}
