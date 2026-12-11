import GifItCore
import SwiftUI

struct SettingsView: View {
  @ObservedObject var model: AppModel

  private var qualityHint: String {
    switch model.settings.gifQuality {
    case .low: "Small files"
    case .standard: "Everyday demos"
    case .high: "Smooth animations, larger files"
    }
  }

  var body: some View {
    Form {
      Section {
        HStack {
          ForEach(CaptureMode.allCases, id: \.self) { mode in
            Button {
              model.requestCapture(mode)
            } label: {
              Label(
                mode == .frontmostWindow ? "Capture Window" : "Capture Screen",
                systemImage: mode == .frontmostWindow ? "macwindow" : "display"
              )
              .frame(maxWidth: .infinity)
            }
          }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!model.canCapture)
      }

      Section("Shortcuts") {
        ForEach(CaptureMode.allCases, id: \.self) { mode in
          let editing = model.editingShortcut == mode
          LabeledContent(mode.title) {
            Button(editing ? "Cancel" : model.settings[shortcutFor: mode].displayName) {
              if editing {
                model.cancelShortcutRecording()
              } else {
                model.beginShortcutRecording(for: mode)
              }
            }
            .disabled(!editing && !model.canCapture)
            .frame(minWidth: 90)
          }
        }
        Text(
          model.editingShortcut == nil
            ? "Current Screen records the display under the pointer. Either shortcut stops recording."
            : model.statusMessage
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }

      Section("Output") {
        Picker(
          "Format",
          selection: Binding(
            get: { model.settings.format },
            set: { value in model.setFormat(value) }
          )
        ) {
          Text("GIF").tag(CaptureFormat.gif)
          Text("MP4").tag(CaptureFormat.mp4)
        }
        .pickerStyle(.segmented)

        if model.settings.format == .gif {
          Picker(
            "GIF quality",
            selection: Binding(
              get: { model.settings.gifQuality },
              set: { value in model.setGIFQuality(value) }
            )
          ) {
            ForEach(GIFQuality.allCases, id: \.self) { quality in
              Text(quality.displayName).tag(quality)
            }
          }
          .pickerStyle(.segmented)

          Text(
            "\(Int(model.settings.gifQuality.framesPerSecond)) fps · "
              + "up to \(Int(model.settings.gifQuality.maximumPixelDimension)) px on the long edge · \(qualityHint)"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }

        Picker(
          "Destination",
          selection: Binding(
            get: { model.settings.destination },
            set: { value in model.setDestination(value) }
          )
        ) {
          Text("Clipboard").tag(DestinationKind.clipboard)
          Text("Folder").tag(DestinationKind.folder)
        }
        .pickerStyle(.segmented)

        if model.settings.destination == .folder {
          HStack {
            Text(model.settings.folderPath ?? "No folder selected")
              .lineLimit(1)
              .truncationMode(.middle)
              .foregroundStyle(model.settings.folderPath == nil ? Color.secondary : Color.primary)
            Spacer()
            Button("Choose…", action: model.chooseFolder)
            Button("Reveal", action: model.revealDestinationFolder)
              .disabled(model.settings.folderPath == nil)
          }
        }
      }

      Section("Recording") {
        Toggle(
          "Include cursor",
          isOn: Binding(
            get: { model.settings.includesCursor },
            set: { value in model.setIncludesCursor(value) }
          ))
        Toggle(
          "Show mouse click rings",
          isOn: Binding(
            get: { model.settings.showsMouseClicks },
            set: { value in model.setShowsMouseClicks(value) }
          ))
        LabeledContent("Maximum duration", value: "30 seconds")
      }

      Section("Permission") {
        HStack {
          Label(
            model.screenRecordingGranted ? "Screen Recording allowed" : "Screen Recording required",
            systemImage: model.screenRecordingGranted
              ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .foregroundStyle(model.screenRecordingGranted ? Color.green : Color.orange)
          Spacer()
          Button("Request Access", action: model.requestScreenRecordingAccess)
        }
      }

      Text(model.statusMessage)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(2)
    }
    .formStyle(.grouped)
    .padding()
    .frame(width: 520, height: 620)
    .onDisappear { model.cancelShortcutRecording() }
  }
}
