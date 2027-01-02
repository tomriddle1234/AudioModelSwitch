import SwiftUI
import AppKit

private let accent = Color(red:0.38, green:0.87, blue:0.76)
private let warm = Color(red:0.98,green:0.76,blue:0.40)
private let faint = Color.white.opacity(0.55)
private let hairline = Color.white.opacity(0.10)
private let base = Color(red:0.075,green:0.086,blue:0.105)
private let label = ["L","R","C","SUB","Ls","Rs"]
private let trims = ["−6.25","−7.65","−28.30","—","−15.10","−14.90"]
private let room = (try? JSONDecoder().decode([String:[[Double]]].self, from:Data(contentsOf:Assets.filters))) ?? [:]
private struct EQSlot: View {
    let speaker: String
    let on: Bool
    let enabled: Bool
    let bands: [[Double]]
    private final class Disclosure: ObservableObject { @Published var visible = false }
    @StateObject private var popover = Disclosure()
    var body: some View {
        Button { popover.visible.toggle() } label: {
            HStack(spacing:4) {
                Text(!on ? "关闭" : !enabled ? "旁通" : bands.isEmpty ? "—" : "\(bands.count) 段")
                if on && !bands.isEmpty { Image(systemName:"chevron.right").font(.system(size:9)) }
            }.foregroundColor(on && enabled ? accent:faint).frame(width:64,alignment:.trailing)
        }.buttonStyle(.plain).disabled(!on || bands.isEmpty)
         .help("查看该音箱的校正参数")
         .popover(isPresented:$popover.visible,arrowEdge:.trailing) {
             VStack(alignment:.leading,spacing:10) {
                 Text(speaker + "   ·   参数均衡").font(.headline)
                 Grid(alignment:.trailing,horizontalSpacing:25,verticalSpacing:9) {
                     GridRow { Text("频率 Hz"); Text("Q"); Text("增益 dB") }.foregroundColor(.secondary)
                     ForEach(bands.indices,id:\.self) { k in
                         let b = bands[k]
                         if b.count == 3 {
                             GridRow { Text(String(format:"%.1f",b[0])); Text(db(b[1])); Text(db(b[2])).foregroundColor(accent) }
                         }
                     }
                 }.monospacedDigit()
             }.padding(20).preferredColorScheme(.dark)
         }
    }
}
private func db(_ d: Double) -> String { String(format:"%.2f",d).replacingOccurrences(of:"-",with:"−") }

private struct ChannelMap: View, Equatable {
    let mode: Mode
    let bassReady: Bool
    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let origin = CGPoint(x:w*0.5,y:h*0.6)
            let xy: [CGPoint] = [CGPoint(x:w*0.19,y:h*0.25),CGPoint(x:w*0.81,y:h*0.25),
                                 CGPoint(x:w*0.5,y:h*0.17),CGPoint(x:w*0.16,y:h*0.56),
                                 CGPoint(x:w*0.21,y:h*0.82),CGPoint(x:w*0.79,y:h*0.82)]
            ZStack {
                ForEach([0.46,0.84,1.23], id:\.self) { ratio in
                    Circle().stroke(hairline,style:StrokeStyle(lineWidth:0.8,dash:[3,5]))
                        .frame(width:h*ratio,height:h*ratio).position(origin)
                }
                ForEach(0..<6,id:\.self) { i in
                    let on = mode != .recording && mode.buses.contains(i+1)
                    let color = on ? (i == 3 && !bassReady ? warm : accent) : Color.white.opacity(0.28)
                    Path { line in line.move(to:origin); line.addLine(to:xy[i]) }
                        .stroke(color.opacity(on ? 0.5 : 0.28),style:StrokeStyle(lineWidth:1.3,dash:on ? []:[3,5]))
                    HStack(spacing:6) {
                        Image(systemName:i == 3 ? "circle.circle.fill":"hifispeaker.fill")
                        Text(label[i]).font(.system(size:14,weight:.bold,design:.rounded))
                    }.frame(width:75,height:36)
                        .foregroundColor(color)
                        .background(base.overlay(color.opacity(0.055)))
                        .overlay(RoundedRectangle(cornerRadius:9).stroke(color.opacity(0.65)))
                        .background(color.opacity(0.10)).clipShape(RoundedRectangle(cornerRadius:9)).position(xy[i])
                }
                Image(systemName:mode == .recording ? "headphones":"person.fill").font(.system(size:18))
                    .frame(width:38,height:38).foregroundColor(.white)
                    .background(Circle().fill(Color(white:0.20))).position(origin)
            }
        }.background(Color.black.opacity(0.13)).clipShape(RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).stroke(hairline))
    }
}

private struct Comparison: View {
    let records: CombinedSPL
    let selected: String
    @State private var expanded = false
    private let rows = [
        ("stereo","2.0"),("stereo21","2.1"),("five","5.0"),
        ("surround51","5.1"),("surround51Alt","5.1 · 低频管理"),
        ("phantom41","4.1"),("phantom41Alt","4.1 · 低频管理"),
        ("rear","仅环绕"),("rearAlt","环绕 · 缩混")
    ]
    var body: some View {
        Button { expanded.toggle() } label: {
            Image(systemName:"tablecells").font(.system(size:15)).foregroundColor(accent)
        }.buttonStyle(.plain).help("比较所有模式的合播声压").accessibilityLabel("合播声压对照表")
            .popover(isPresented:$expanded,arrowEdge:.trailing) {
                VStack(alignment:.leading,spacing:14) {
                    Text("工作听音位 实测声压 · 合播").font(.title3.bold())
                    Text("\(records.date)    ·    REW  dB(C) 慢档    ·    参考档 0 dB    /    低电平 −12 dB").foregroundColor(.secondary)
                    Grid(alignment:.trailing,horizontalSpacing:20,verticalSpacing:10) {
                        GridRow {
                            Text("模式").gridColumnAlignment(.leading)
                            Text("参考 · 开 EQ").foregroundColor(accent)
                            Text("参考 · 关 EQ").foregroundColor(warm)
                            Text("低 · 开 EQ")
                            Text("开 + 等响")
                            Text("低 · 关 EQ")
                            Text("关 + 等响")
                        }.foregroundColor(.secondary)
                        ForEach(rows.indices,id:\.self) { i in
                            let key = rows[i].0
                            GridRow {
                                Text(rows[i].1)
                                Text(records.centre.eqOn[key].map(db) ?? "—").fontWeight(.semibold)
                                Text(records.centre.eqOff[key].map(db) ?? "—").fontWeight(.semibold)
                                Text(records.eqOn[key].map(db) ?? "—")
                                Text(records.verifiedEQ[key].map(db) ?? "—")
                                Text(records.eqOff[key].map(db) ?? "—")
                                Text(records.verifiedDry?[key].map(db) ?? "—")
                            }.foregroundColor(selected == key ? accent : .primary)
                        }
                    }.monospacedDigit()
                    Text("参考档两列均开启模式等响。原 3/4 接线，实际节目响度随各声道内容变化。")
                        .font(.callout).foregroundColor(.secondary)
                }.padding(20).preferredColorScheme(.dark)
            }
    }
}

struct Panel: View {
    static let width: CGFloat = 1140
    static let height: CGFloat = 744
    @ObservedObject var session: Session
    private var profile: Profile { session.profile }
    private var mode: Mode { profile.mode }
    private var bass: Bass { profile.bass }
    private var recording: Bool { mode == .recording }
    private let eqName = "校正 EQ"
    private var routing: String {
        switch mode {
        case .recording: return "UMC1820 录音输入保持独立。DAW 返听送 BlackHole 1/2，耳机监听省略 LFE。"
        case .stereo: return "仅输出左右主箱。多声道的中置、环绕折入左右，省略 LFE。"
        case .five: return "五只音箱独立全频输出，省略 LFE。双声道素材保留原声。"
        case .surround51: return "五路独立输出。独立 LFE 限带 120 Hz，低频管理可选。"
        case .phantom41: return "中置以 −3.01 dB 分别送往左右，保留环绕与 LFE。"
        case .stereo21: return "左右主箱高通，低频合并送 T10。独立 LFE 单独限带。"
        case .rear: return profile.surroundFeed ? "将立体声或多声道缩混送到两只环绕箱。" : "只监听输入 5 / 6。双声道素材在此设置下静音。"
        }
    }
    var body: some View {
        HStack(spacing:0) {
            sidebar
            Rectangle().fill(hairline).frame(width:1)
            VStack(alignment:.leading,spacing:10) {
                header
                HStack(spacing:18) {
                    if recording { headphonePanel }
                    else {
                        ChannelMap(mode:mode,bassReady:bass.ready).equatable()
                        outputTable
                    }
                }.frame(height:252)
                if !recording {
                    HStack(spacing:6) {
                        Image(systemName:"info.circle")
                        Text("REW  ·  单箱与合播分开测量，均为历史记录。中置和 T10 沿用原 3/4 路，换线后需复测。")
                    }.font(.system(size:12)).foregroundColor(Color.white.opacity(0.68))
                }
                masterStrip
                options
                if mode == .recording {
                    Label("PHONES 选 3/4，MIX 拧到 PB。硬件直通可绕过静音，切回音箱前请先关麦克风返听。",systemImage:"exclamationmark.triangle")
                        .font(.system(size:12)).foregroundColor(warm)
                } else if session.prefs.master > 0 {
                    Label("正增益仅用于偏轻的素材。强信号、折混或 LFE 可能削波，请预留数字余量。",systemImage:"exclamationmark.triangle.fill")
                        .font(.system(size:13,weight:.medium)).foregroundColor(warm)
                } else if mode == .stereo || mode == .stereo21 || mode == .phantom41 || (mode == .rear && profile.surroundFeed) || (mode.usesSub && (profile.manageBass || bass.lfeDB > 0)) {
                    Label("多路相加可能削波。带炮模式建议从 −12 dB 开始，折混时请预留余量。",systemImage:"info.circle")
                        .font(.system(size:12)).foregroundColor(faint)
                }
                Spacer(minLength:0)
                footer
            }.padding(24)
        }.frame(width:Self.width,height:Self.height).background(base)
            .preferredColorScheme(.dark).foregroundColor(.white).tint(accent)
    }
    private var sidebar: some View {
        VStack(alignment:.leading, spacing:7) {
            HStack(spacing:10) {
                Image(systemName:"waveform").font(.system(size:24,weight:.semibold)).foregroundColor(accent)
                VStack(alignment:.leading,spacing:2) {
                    Text("Audio Model").font(.system(size:18,weight:.bold))
                    Text("SWITCH  PRO").font(.system(size:11,weight:.bold)).tracking(2.3).foregroundColor(accent)
                }
            }.padding(.leading,9).padding(.vertical,14)
            Text("监听模式").foregroundColor(faint).padding(.top,12).padding(.leading,10).padding(.bottom,4)
            ForEach(Mode.allCases) { m in
                let selected = mode == m
                Button {session.select(m)} label: {
                    HStack(spacing:9) {
                        Text(m.tag).font(.system(size:m == .rear ? 14:17,weight:.semibold,design:.rounded)).frame(width:46,alignment:.leading)
                        Text(m.title).font(.system(size:14,weight:.medium))
                        Spacer()
                        Text("\(m.index+1)").font(.system(size:12,design:.monospaced))
                            .frame(width:19,height:21).background(RoundedRectangle(cornerRadius:4).stroke(Color.white.opacity(0.2)))
                    }.padding(.horizontal,11).frame(height:45)
                        .foregroundColor(selected ? accent : Color.white.opacity(0.82))
                        .background(RoundedRectangle(cornerRadius:9).fill(selected ? accent.opacity(0.13):Color.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character(String(m.index+1))),modifiers:[])
                    .disabled(session.busy)
            }
            Spacer()
            VStack(alignment:.leading,spacing:11) {
                Text("设备").foregroundColor(faint)
                device("UMC1820",session.status.interfaceOK)
                device("BlackHole 16ch",session.status.loopbackOK)
                HStack {
                    Image(systemName:"slider.horizontal.3")
                    Text("48 kHz  ·  5.1 PCM")
                }.foregroundColor(faint)
            }.padding(.leading,10).padding(.bottom,12)
        }.padding(16).frame(width:238).background(Color.white.opacity(0.033))
    }
    private func device(_ title:String,_ ok:Bool) -> some View {
        HStack {
            Circle().fill(ok ? accent:warm).frame(width:7,height:7)
            Text(title).font(.system(size:14,weight:.medium))
            Spacer()
            Text(ok ? "就绪":"待配置").foregroundColor(ok ? faint:warm).font(.system(size:12))
        }.padding(.trailing,8)
    }
    private var header: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(mode.tag).foregroundColor(accent).font(.system(size:29,weight:.bold,design:.rounded))
                Text(mode.title).font(.system(size:24,weight:.bold))
                Spacer()
                if recording {
                    Label("耳机 EQ 已关闭", systemImage:"lock.fill")
                        .font(.system(size:15,weight:.medium)).foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal,14).padding(.vertical,10)
                        .background(RoundedRectangle(cornerRadius:12).fill(Color.white.opacity(0.065)))
                } else {
                    HStack(spacing:10) {
                        Image(systemName:"slider.horizontal.3")
                        Text(eqName).font(.system(size:16,weight:.semibold))
                        Text(profile.eq ? "已开启" : "已关闭").font(.system(size:14,weight:.medium))
                            .foregroundColor(profile.eq ? accent : warm)
                        Toggle(eqName,isOn:Binding(get:{profile.eq},set:{ value in
                            if value != session.profile.eq { session.toggleEQ() }
                        })).labelsHidden().toggleStyle(.switch).disabled(session.busy)
                    }.padding(.horizontal,14).padding(.vertical,8)
                        .background(RoundedRectangle(cornerRadius:12).fill((profile.eq ? accent : warm).opacity(0.10)))
                        .help("按模式单独记忆。关闭后保留分频、延时和保护。")
                }
            }
            Text(routing).foregroundColor(Color.white.opacity(0.74)).font(.system(size:14))
        }
    }
    private var headphonePanel: some View {
        HStack(spacing:18) {
            VStack(spacing:16) {
                Image(systemName:"headphones").font(.system(size:48)).foregroundColor(accent)
                Text("PHONES   3 / 4").font(.system(size:22,weight:.semibold,design:.rounded))
                Text("立体声返听  ·  不处理录音输入").foregroundColor(faint)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(RoundedRectangle(cornerRadius:14).fill(accent.opacity(0.05)))
            VStack(alignment:.leading,spacing:10) {
                Text("耳机输出").font(.headline)
                ForEach(0..<2,id:\.self) { i in
                    Divider()
                    HStack {
                        Text(i == 0 ? "03    左耳 L" : "04    右耳 R")
                        Spacer()
                        Text(db(profile.levelDB) + " dB").monospacedDigit().foregroundColor(accent)
                    }
                }
                Divider()
                Text("耳机电平独立保存").foregroundColor(accent)
                Text("返听保留输出限幅保护").font(.callout).foregroundColor(faint)
            }.padding(.horizontal,8).frame(width:249)
        }
    }
    private func splCell(_ bus: Int?, eq: Bool) -> some View {
        let selected = eq == profile.eq
        let color = eq ? accent : warm
        let value = bus.flatMap { Assets.spl?.reading($0,eq:eq) }
        let title = eq ? "EQ 开" : "EQ 关"
        let caption = bus == nil ? title : (value.map(db) ?? "未测")
        return Text(caption)
            .font(.system(size:bus == nil ? 13 : 14,weight:selected ? .semibold : .regular))
            .monospacedDigit().foregroundColor(selected ? color : Color.white.opacity(0.73))
            .frame(width:72,height:31)
            .background(selected ? color.opacity(0.095) : .clear)
            .accessibilityLabel(bus == nil ? title : "\(title) \(caption)" + (value == nil ? "" : " dB(C)"))
    }
    private var outputTable: some View {
        VStack(spacing:0) {
            HStack(spacing:7) {
                Text("工作听音位 实测声压 · 单箱").font(.system(size:16,weight:.semibold))
                Text("dB(C) 慢档").font(.system(size:12)).foregroundColor(faint)
                Spacer()
                Text(Assets.spl?.date ?? "记录缺失").font(.system(size:12)).foregroundColor(faint)
            }.frame(height:28).padding(.bottom,2)
            HStack(spacing:6) {
                Text("输出").frame(width:73,alignment:.leading)
                Text("衰减 dB").frame(width:69,alignment:.trailing)
                Spacer(minLength:2)
                splCell(nil,eq:true)
                splCell(nil,eq:false)
                Text("滤波").frame(width:64,alignment:.trailing)
            }.foregroundColor(faint).font(.system(size:12,weight:.medium))
            ForEach(0..<6,id:\.self) { i in
                let on = mode.buses.contains(i+1)
                let entries = i == 3 ? bass.filters : (room[["L","R","C","SUB","BL","BR"][i]] ?? [])
                Rectangle().fill(hairline).frame(height:1)
                HStack(spacing:6) {
                    HStack(spacing:7) {
                        Text("0\(Wiring.speakers[i])").foregroundColor(faint).font(.system(size:12,design:.monospaced))
                        Text(label[i]).fontWeight(.semibold)
                    }.frame(width:73,alignment:.leading)
                    Text(i == 3 ? (bass.trimDB.map(db) ?? "待测"):trims[i])
                        .monospacedDigit().frame(width:69,alignment:.trailing)
                    Spacer(minLength:2)
                    splCell(i,eq:true)
                    splCell(i,eq:false)
                    EQSlot(speaker: label[i],on:on,enabled:profile.eq,bands:entries)
                }.font(.system(size:14)).opacity(on ? 1:0.62)
            }
        }.frame(width:428)
        .help("ECM8000 原工作位相对读数，未独立标定。主箱、中置和环绕用 Speaker Cal，T10 用 Sub Cal。各列按当时电平记录，不随音量或配置变化。")
    }
    private var masterStrip: some View {
        let prefs = session.prefs
        let enabled = prefs.matchModes == true
        let offset = prefs.compensation
        return HStack(spacing:17) {
            MonitorDial(value:prefs.master,phones:recording,set:session.setMaster).id(recording)
            VStack(alignment:.leading,spacing:6) {
                Text(recording ? "耳机音量" : "监听总音量").foregroundColor(faint)
                Text(String(format:prefs.master > 0 ? "+%.1f dB" : "%.1f dB",prefs.master).replacingOccurrences(of:"-",with:"−"))
                    .font(.system(size:27,weight:.semibold,design:.rounded)).monospacedDigit().foregroundColor(prefs.master > 0 ? warm : .white)
                HStack(spacing:8) {
                    Button("− 0.5"){ session.setMaster(prefs.master - 0.5) }.disabled(prefs.master <= -80)
                    Button("+ 0.5"){ session.setMaster(prefs.master + 0.5) }.disabled(prefs.master >= (recording ? 0 : MonitorScale.boost))
                }
            }.frame(width:143,alignment:.leading)
            Divider().frame(height:88)
            if recording {
                VStack(alignment:.leading,spacing:8) {
                    Text("耳机电平单独记忆").font(.headline)
                    Text("不参与音箱等响，录音输入保持原电平。").foregroundColor(faint)
                }
                Spacer()
            } else {
                VStack(alignment:.leading,spacing:10) {
                    Toggle("模式等响",isOn:Binding(get:{enabled},set:session.setMatching))
                        .toggleStyle(.switch).font(.system(size:16,weight:.semibold))
                        .help("开启回到 12 点参考档，约 83.5 dB(C)。关闭恢复原旋钮值。没有对应实测时暂停补偿。")
                    Text(offset.map { enabled ? "补偿  \(db($0)) dB" : "补偿关闭" } ?? "当前路由未测")
                        .foregroundColor(offset == nil ? warm : enabled ? accent : faint)
                    Text("总增益  \(db(profile.levelDB)) dB").foregroundColor(profile.levelDB > 0 ? warm : .white)
                }.frame(width:161,alignment:.leading).monospacedDigit()
                Divider().frame(height:88)
                combinedColumn
            }
        }.padding(.horizontal,16).padding(.vertical,4)
         .background(RoundedRectangle(cornerRadius:14).fill(Color.white.opacity(0.055)))
         .disabled(session.busy)
    }
    private var combinedColumn: some View {
        let ref = Assets.combined
        let value = ref?.reading(session.prefs.measurementProfile,baseline:Assets.measured)
        let enabled = session.prefs.matchModes == true
        let verified = enabled && value != nil ? ref?.verified(profile) : nil
        let key = ref?.key(profile) ?? ""
        let work = value != nil && profile.eq ? ref?.work : nil
        let centre = value == nil ? nil : ref?.centreReading(profile)
        let main = enabled ? centre : work?.unity[key]
        let reference = main == nil ? "低电平 · 旋钮 −12 dB" : enabled ? "工作参考 · 旋钮 0 dB" : "原电平 · 旋钮 0 dB"
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("工作听音位 实测声压 · \(mode.buses.count) 箱合播")
                    .font(.system(size:15,weight:.semibold))
                Spacer()
                if let ref { Comparison(records:ref,selected:ref.key(profile)) }
            }
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text((main ?? verified ?? value).map(db) ?? "未测").font(.system(size:26,weight:.semibold,design:.rounded))
                    .foregroundColor(profile.eq ? accent : warm).monospacedDigit()
                Text("dB(C)").foregroundColor(faint)
                Text(profile.eq ? "EQ 开" : "EQ 关")
            }
            if value != nil {
                Text(reference + (verified == nil ? " · 等响关" : " · 等响开")).foregroundColor(faint)
            }
            if mode.usesSub && session.prefs.upstreamLFE == true {
                Text("沿用上游未加增益的记录").foregroundColor(warm)
            }
            if value == nil { Text(enabled ? "等响已暂停" : "此配置没有合播记录").foregroundColor(warm) }
            else if enabled && verified == nil { Text("等响后未复测").foregroundColor(warm) }
            else if !enabled, let reading = centre {
                Text("等响开 · 0 dB  \(db(reading)) dB(C)").foregroundColor(accent)
            } else if enabled, let centre, session.prefs.master != 0 {
                Text("当前旋钮 · 同信号估算  \(db(centre + session.prefs.master)) dB(C)").foregroundColor(faint)
            } else if enabled && main != nil {
                Text("目标 83.5 dB(C) · 参考噪声").foregroundColor(accent)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .help("ECM8000 相对读数，C 慢档。REW 双频带参考噪声，主声道各 −20 dBFS，4.1 / 5.1 的独立 LFE 为 −30 dBFS。2.0 / 2.1 使用同一对输入。合播记录不随旋钮变化。")
    }
    private var options: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("信号路由").fontWeight(.medium)
                Spacer()
                if mode.usesSub {
                    Toggle("上游已加 10 dB",isOn:Binding(get:{session.prefs.upstreamLFE == true},
                        set:{v in session.change{$0.upstreamLFE=v}}))
                        .help("仅当解码器或 DAW 已给独立 LFE 加 10 dB 时开启。重定向低频不受影响。")
                }
                if mode == .rear {
                    Picker("信号源",selection:Binding(get:{profile.surroundFeed},set:{v in session.change{$0.surroundFeed=v}})){
                        Text("独听 Ls / Rs").tag(false)
                        Text("立体声缩混").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:233)
                } else if mode == .phantom41 || mode == .surround51 {
                    Toggle("主箱低频管理",isOn:Binding(get:{profile.manageBass},set:{v in session.change{$0.manageBass=v}}))
                } else if mode == .stereo21 {
                    Text("LR4  ·  24 dB/oct").foregroundColor(faint)
                } else {
                    if mode == .recording {
                        Text(session.active?.mode == .recording && !session.busy
                             ? "耳机 3/4  ·  六路音箱已静音" : "耳机 3/4  ·  等待确认音箱静音")
                    } else {
                        Text("主声道全频  ·  低音炮关闭").foregroundColor(faint)
                    }
                }
            }
            HStack {
                if mode.usesSub {
                    if profile.manageBass || mode == .stereo21 {
                        Text("\(Int(bass.crossover)) Hz\(bass.trimDB == nil ? " 候选":"")  ·  重定向 \(db(bass.bassDB)) dB  ·")
                    }
                    Text("LFE \(bass.lfeDB > 0 ? "+" : "")\(db(bass.lfeDB)) dB  ·  \(bass.polarityInverted ? "反相":"正相")  ·  \(db(bass.delayMs)) ms")
                } else {
                    Text("系统默认输出    \(session.status.defaultName)")
                }
                Spacer()
                if recording {
                    Text("仅输出至 3 / 4").foregroundColor(accent)
                } else {
                    Text(!bass.ready ? "T10 · 8 路待确认" : session.prefs.bass == Assets.migratedPreview ? "T10 · 沿用原测量" : "T10 · 已导入")
                        .foregroundColor(bass.ready ? accent:warm)
                }
            }.foregroundColor(faint)
        }.font(.system(size:13)).padding(10).background(RoundedRectangle(cornerRadius:12).fill(Color.white.opacity(0.04))).disabled(session.busy)
    }
    private var footer: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                Text(session.busy ? "切换中":session.running ? "监听中":"预览")
                    .font(.system(size:13,weight:.bold))
                    .foregroundColor(session.running ? accent:.white).padding(.horizontal,10).padding(.vertical,5)
                    .background(Capsule().fill(Color.white.opacity(0.09)))
                Text(session.message ?? session.hint)
                    .font(.system(size:13)).foregroundColor(session.message != nil || session.locked ? warm:Color.white.opacity(0.74))
                    .lineLimit(2).help(session.message ?? session.hint)
                Spacer()
            }.frame(height:37)
            HStack(spacing:12) {
                if !recording {
                    if !bass.ready {
                        Button("核对 7/8 接线"){session.useMeasuredBass()}.disabled(session.running || session.busy)
                    }
                    Button("导入 T10…"){session.loadCalibration()}.disabled(session.running || session.busy)
                }
                Button("导出路由…"){session.exportConfig()}.disabled(session.locked || session.busy)
                if !session.status.loopbackOK {
                    Button("配置设备…") { Self.setup() }
                }
                Spacer()
                Button { if session.running {session.stop()} else {session.start()} } label:{
                    Label(session.running ? "断开并恢复":"接入监听",systemImage:"power")
                        .font(.system(size:14,weight:.bold)).padding(.horizontal,13).frame(height:35)
                        .foregroundColor(base).background(RoundedRectangle(cornerRadius:9).fill(session.running ? warm:accent))
                }.buttonStyle(.plain).disabled(session.busy || (!session.running && !session.ready))
            }.controlSize(.large)
        }
    }
    static func setup() {
        let dir = Bundle.main.bundleURL.deletingLastPathComponent()
        let pkg = dir.appendingPathComponent("BlackHole16ch-0.7.1.pkg")
        if FileManager.default.fileExists(atPath:pkg.path) && !Hardware.inspect().loopbackOK && Hardware.inspect().detail.contains("未找到 BlackHole") {
            NSWorkspace.shared.activateFileViewerSelecting([pkg])
        } else { NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Audio MIDI Setup.app")) }
    }
}
