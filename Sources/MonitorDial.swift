import SwiftUI

struct MonitorDial: View {
    let value: Double
    let phones: Bool
    let set: (Double) -> Void
    @State private var anchor: Double?
    @State private var scale: Double = 0.2
    private var fraction: Double { MonitorScale.position(value,phones:phones) }
    private let mint = Color(red:0.38,green:0.87,blue:0.76)
    private let amber = Color(red:1,green:0.68,blue:0.27)
    private func tick(_ i: Int) -> Color {
        if !phones && i == 20 { return .white }
        let color = !phones && i > 20 ? amber : mint
        return Double(i)/40 <= fraction ? color : color.opacity(0.3)
    }
    var body: some View {
        ZStack {
            ForEach(0..<41,id:\.self) { i in
                Capsule().fill(tick(i))
                    .frame(width:i % 5 == 0 ? 2:1,height:i % 5 == 0 ? 7:4)
                    .offset(y:-56).rotationEffect(.degrees(-140+Double(i)*7))
            }
            Circle().trim(from:0,to:280/360).stroke(.white.opacity(0.10),lineWidth:4)
                .rotationEffect(.degrees(130)).padding(11)
            Circle().trim(from:0,to:fraction*280/360).stroke(mint,style:StrokeStyle(lineWidth:4,lineCap:.round))
                .rotationEffect(.degrees(130)).padding(11)
            if value > 0 {
                Circle().trim(from:140/360,to:fraction*280/360).stroke(amber,style:StrokeStyle(lineWidth:4,lineCap:.round))
                    .rotationEffect(.degrees(130)).padding(11)
            }
            Circle().fill(LinearGradient(colors:[Color(white:0.32),Color(white:0.12)],startPoint:.top,endPoint:.bottom))
                .overlay(Circle().stroke(.white.opacity(0.23),lineWidth:1))
                .shadow(color:.black.opacity(0.55),radius:4,y:3).padding(17)
            Capsule().fill(value > 0 ? amber : mint).frame(width:4,height:18).offset(y:-32)
                .rotationEffect(.degrees(-140+fraction*280))
            if !phones {
                Text("0").font(.system(size:13,weight:.bold,design:.rounded))
                    .foregroundStyle(.white.opacity(0.84))
            }
            Text(phones ? "−80      0" : "−80    +12").font(.system(size:10,weight:.medium,design:.rounded))
                .foregroundStyle(.secondary).offset(y:52)
        }.frame(width:122,height:122).contentShape(Circle())
        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { drag in
            if anchor == nil {
                anchor = value
                scale = NSEvent.modifierFlags.contains(.shift) ? 0.025 : 0.2
            }
            let initial = anchor ?? value
            let distance = -Double(drag.translation.height)
            if phones || scale < 0.1 { set(initial + distance*scale); return }
            // A detent at zero and finer pointer travel above reference.
            let start = initial > 0 ? initial*16 + 4 : initial < 0 ? initial*5 - 4 : 0
            let x = start + distance
            set(x > 4 ? (x-4)/16 : x < -4 ? (x+4)/5 : 0)
        }.onEnded { _ in anchor = nil })
        .accessibilityElement().accessibilityLabel("监听总音量")
        .accessibilityValue(String(format:"%.1f dB",value))
        .accessibilityAdjustableAction { direction in set(value + (direction == .increment ? 0.5 : -0.5)) }
        .help("上下拖动，按住 Shift 精调。耳机上限 0 dB，音箱 12 点为参考，右侧可增益至 +12 dB。")
    }
}
