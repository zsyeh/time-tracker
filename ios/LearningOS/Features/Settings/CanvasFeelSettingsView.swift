import SwiftUI

public struct CanvasFeelSettingsView: View {
    @State private var store = CanvasFeelSettingsStore.shared
    @State private var appliedBanner: String? = nil

    public init() {}

    public var body: some View {
        Form {
            if let appliedBanner {
                Section {
                    Label(appliedBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            // 1. One-tap scene presets
            Section {
                let matched = store.config.matchingPresetKind()
                ForEach(CanvasFeelPresetKind.allCases) { kind in
                    Button {
                        store.applyPreset(kind)
                        flashBanner("已切换画板预设：\(kind.title)")
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: matched == kind ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(matched == kind ? Color.accentColor : .secondary)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(kind.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("快捷画板预设")
            } footer: {
                Text(store.config.matchingPresetKind() == nil
                     ? "当前处于「自定义参数」模式，下方所有滑块会实时生效于全屏与非全屏画布。"
                     : "选择预设后会立刻同步到所有画布，也可在下方任意微调单项参数。")
            }

            // 2. Scroll physics & Zoom bounds
            Section("滑动阻尼与方向") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("滑动阻尼（减速率）")
                        Spacer()
                        Text(String(format: "%.3f", store.config.scrollDecelerationRate))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.scrollDecelerationRate },
                            set: { store.config.scrollDecelerationRate = $0 }
                        ),
                        in: 0.980...0.998,
                        step: 0.001
                    )
                    HStack(spacing: 8) {
                        dampingChip(title: "强阻尼 0.985", value: 0.985)
                        dampingChip(title: "均衡 0.990", value: 0.990)
                        dampingChip(title: "丝滑 0.998", value: 0.998)
                    }
                    Text("数值越小停得越快（GoodNotes 风格），0.998 为系统原生惯性。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Picker("允许滑动方向", selection: Binding(
                        get: { store.config.scrollDirectionMode },
                        set: { store.config.scrollDirectionMode = $0 }
                    )) {
                        ForEach(CanvasScrollDirectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(store.config.scrollDirectionMode.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Toggle("纵向边缘回弹", isOn: Binding(
                    get: { store.config.verticalBounceEnabled },
                    set: { store.config.verticalBounceEnabled = $0 }
                ))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("最小缩放比例")
                        Spacer()
                        Text("\(Int(store.config.minimumZoomPercent.rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.minimumZoomPercent },
                            set: { store.config.minimumZoomPercent = $0 }
                        ),
                        in: 40...100,
                        step: 5
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("最大缩放比例")
                        Spacer()
                        Text("\(Int(store.config.maximumZoomPercent.rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.maximumZoomPercent },
                            set: { store.config.maximumZoomPercent = $0 }
                        ),
                        in: 200...500,
                        step: 25
                    )
                }
            }

            // 3. Palm rejection, touch radius & hover thresholds
            Section {
                Toggle("落笔瞬间打断掌触拖动与缩放", isOn: Binding(
                    get: { store.config.cancelGestureOnPencilDown },
                    set: { store.config.cancelGestureOnPencilDown = $0 }
                ))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("抬笔后双指捏合冷却")
                        Spacer()
                        Text(String(format: "%.2f s", store.config.postPencilPinchCooldown))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.postPencilPinchCooldown },
                            set: { store.config.postPencilPinchCooldown = $0 }
                        ),
                        in: 0.0...0.60,
                        step: 0.02
                    )
                    Text("越小双指缩放越跟手；越大越能防止连续写字间隙手掌误缩放。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("滑动掌触半径阈值")
                        Spacer()
                        Text(store.config.panPalmRadiusThreshold <= 0
                             ? "已关闭"
                             : "\(Int(store.config.panPalmRadiusThreshold.rounded())) pt")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.panPalmRadiusThreshold <= 0 ? 95 : store.config.panPalmRadiusThreshold },
                            set: { store.config.panPalmRadiusThreshold = $0 >= 94.5 ? 0 : $0 }
                        ),
                        in: 35...95,
                        step: 1
                    )
                    Text("正常指腹通常为 20–45 pt；拉到最右（95）可关闭滑动半径拦截。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("捏合掌触半径阈值")
                        Spacer()
                        Text(store.config.pinchPalmRadiusThreshold <= 0
                             ? "已关闭"
                             : "\(Int(store.config.pinchPalmRadiusThreshold.rounded())) pt")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.pinchPalmRadiusThreshold <= 0 ? 95 : store.config.pinchPalmRadiusThreshold },
                            set: { store.config.pinchPalmRadiusThreshold = $0 >= 94.5 ? 0 : $0 }
                        ),
                        in: 35...95,
                        step: 1
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("最小双指捏合起始间距")
                        Spacer()
                        Text(store.config.minimumPinchStartSpan < 1
                             ? "不限制（最跟手）"
                             : "\(Int(store.config.minimumPinchStartSpan.rounded())) pt")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.minimumPinchStartSpan },
                            set: { store.config.minimumPinchStartSpan = $0 }
                        ),
                        in: 0...80,
                        step: 4
                    )
                }

                Toggle("启用 Apple Pencil 悬停防误触", isOn: Binding(
                    get: { store.config.hoverPalmGuardEnabled },
                    set: { store.config.hoverPalmGuardEnabled = $0 }
                ))

                if store.config.hoverPalmGuardEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("悬停高度触发阈值（zOffset）")
                            Spacer()
                            Text(String(format: "%.2f", store.config.hoverZOffsetThreshold))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { store.config.hoverZOffsetThreshold },
                                set: { store.config.hoverZOffsetThreshold = $0 }
                            ),
                            in: 0.05...1.00,
                            step: 0.05
                        )
                        Text("0.05 = 笔尖极贴近玻璃才触发防误触；1.00 = 全部悬停高度均拦截双指缩放。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("防手掌误触与触摸阈值")
            }

            // 4. Smart Shapes, Hover Preview & Multi-Finger Gestures
            Section {
                Toggle("一笔停顿自动变几何图形（Hold-to-Shape）", isOn: Binding(
                    get: { store.config.holdToShapeEnabled },
                    set: { store.config.holdToShapeEnabled = $0 }
                ))

                if store.config.holdToShapeEnabled {
                    Toggle("直线与箭头 15°/45°/90° 角度吸附", isOn: Binding(
                        get: { store.config.shapeAngleSnapEnabled },
                        set: { store.config.shapeAngleSnapEnabled = $0 }
                    ))
                    Toggle("图形端点对齐 28pt 方格网格", isOn: Binding(
                        get: { store.config.shapeGridSnapEnabled },
                        set: { store.config.shapeGridSnapEnabled = $0 }
                    ))
                }

                Toggle("Apple Pencil 悬停笔尖尺寸预览环", isOn: Binding(
                    get: { store.config.hoverPreviewRingEnabled },
                    set: { store.config.hoverPreviewRingEnabled = $0 }
                ))

                Toggle("双指轻点撤销 / 三指轻点重做", isOn: Binding(
                    get: { store.config.multiFingerTapUndoEnabled },
                    set: { store.config.multiFingerTapUndoEnabled = $0 }
                ))
            } header: {
                Text("智能图形、悬停光标与快捷手势")
            } footer: {
                Text("画直线、箭头/冲激 δ(t)、直角导线、矩形、圆/椭圆、三角形或二维坐标轴后停顿约 0.38 秒自动规整为原生矢量图形；停顿后可继续拖动微调，撤销第 1 步可还原为原手写笔迹。")
            }

            // 5. GoodNotes-style default pen feel
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("默认压力灵敏度")
                        Spacer()
                        Text("\(Int((store.config.defaultPressureSensitivity * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.defaultPressureSensitivity },
                            set: { store.config.defaultPressureSensitivity = $0 }
                        ),
                        in: 0.0...1.0,
                        step: 0.05
                    )
                    Text("0% 为等宽匀速笔触，50% 为系统原生压感，100% 为高动态笔锋。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("默认笔画稳定性（防抖平滑）")
                        Spacer()
                        Text("\(Int((store.config.defaultStrokeStabilization * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.config.defaultStrokeStabilization },
                            set: { store.config.defaultStrokeStabilization = $0 }
                        ),
                        in: 0.0...1.0,
                        step: 0.05
                    )
                    Text("保角防抖算法：滤除手部细微抖动，同时保持数学符号折角（7、√、Σ、∠）锐利不圆钝。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Button {
                    applyDefaultPenFeelToAllSavedPresets()
                } label: {
                    Label("将当前压感与稳定性同步到全部已保存画笔", systemImage: "wand.and.stars")
                }
            } header: {
                Text("笔触压感与笔画稳定性（GoodNotes 风格）")
            } footer: {
                Text("每支画笔也可以在底部工具栏再次点击笔刷图标，单独调节该笔的压力灵敏度与笔画稳定性。")
            }

            Section {
                Button(role: .destructive) {
                    store.resetToDefault()
                    flashBanner("已恢复「跟手均衡」推荐画板设置")
                } label: {
                    Label("恢复默认画板与防误触设置", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .navigationTitle("画板与书写手感")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dampingChip(title: String, value: Double) -> some View {
        let active = abs(store.config.scrollDecelerationRate - value) < 0.0006
        return Button {
            store.config.scrollDecelerationRate = value
        } label: {
            Text(title)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    active ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private func applyDefaultPenFeelToAllSavedPresets() {
        var presets = PencilPresetStore.loadPresets()
        for idx in presets.indices {
            presets[idx].pressureSensitivity = store.config.defaultPressureSensitivity
            presets[idx].strokeStabilization = store.config.defaultStrokeStabilization
        }
        PencilPresetStore.savePresets(presets)
        NotificationCenter.default.post(name: .learningOSPencilPresetsDidChange, object: nil)
        flashBanner("已实时同步压感 \(Int((store.config.defaultPressureSensitivity * 100).rounded()))% / 稳定性 \(Int((store.config.defaultStrokeStabilization * 100).rounded()))% 到全部画笔")
    }

    private func flashBanner(_ text: String) {
        appliedBanner = text
    }
}
