//
//  WebcamSettingsView.swift
//  boringNotch
//
//  Created by Anmol Malhotra on 2026-02-24.
//

import SwiftUI
import Defaults

struct WebcamSettingsView: View {
    @Default(.showMirror) private var showMirror
    @Default(.isMirrored) private var isMirrored
    @Default(.mirrorShape) private var mirrorShape
    let camera: CameraModel

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showMirror) {
                    Text("Enable boring mirror")
                }
                .disabled(!camera.cameraAvailable)
                .settingsSearchAnchor(SearchKey.enableMirror)

                Defaults.Toggle(key: .isMirrored) {
                    Text("Flip video")
                }
                .disabled(!showMirror || !camera.cameraAvailable)
                .settingsSearchAnchor(SearchKey.flipVideo)

                Picker("Camera", selection: Binding(
                    get: { camera.selection },
                    set: { camera.selectCamera($0) }
                )) {
                    Text("Automatic")
                        .tag(CameraSelection.automatic)
                    ForEach(camera.availableCameras) { device in
                        Text(device.name)
                            .tag(CameraSelection.device(device.id))
                    }
                }
                .disabled(!showMirror || !camera.cameraAvailable)
                .settingsSearchAnchor(SearchKey.camera)

                Picker("Frame shape", selection: $mirrorShape) {
                    Text("Circle")
                        .tag(MirrorShapeEnum.circle)
                    Text("Square")
                        .tag(MirrorShapeEnum.rectangle)
                }
                .disabled(!showMirror || !camera.cameraAvailable)
                .settingsSearchAnchor(SearchKey.frameShape)
            } header: {
                Text("General")
            }
            Section {
                Defaults.Toggle(key: .showCameraTab) {
                    Text("Show Camera tab")
                }
                .disabled(!camera.cameraAvailable)
                .settingsSearchAnchor(SearchKey.cameraTab)
            } header: {
                Text("Camera tab")
            } footer: {
                Text("Adds a tab with a larger camera preview to the open notch. The camera only runs while that tab is showing.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .navigationTitle("Mirror")
        .onAppear {
            camera.refresh()
        }
    }
}

extension WebcamSettingsView {
    enum SearchKey: String, SettingsSearchKey {
        case enableMirror
        case flipVideo
        case camera
        case frameShape
        case cameraTab

        static let tab = SettingsTab.mirror

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .enableMirror: .init("Enable boring mirror", section: "General")
            case .flipVideo: .init("Flip video", section: "General")
            case .camera: .init("Camera", section: "General")
            case .frameShape: .init("Frame shape", section: "General")
            case .cameraTab: .init("Show Camera tab", section: "Camera tab")
            }
        }
    }
}
