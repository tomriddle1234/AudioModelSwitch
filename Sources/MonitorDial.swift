import SwiftUI

struct MonitorDial: View {
    let value: Double
    let set: (Double) -> Void
    @State private var anchor: Double?
    @State private var scale: Double = 0.2
    private var fraction: Double { min(1,max(0,(value+80)/80)) }
    private let mint = Color(red:0.38,green:0.87,blue:0.76)
    var body: some View {
        ZStack {
            ForEach(0..<41,id:\.self) { i in
                Capsule().fill(Double(i)/40 <= fraction ? mint : .white.opacity(0.24))
                    .frame(width:i % 5 == 0 ? 2:1,height:i % 5 == 0 ? 7:4)
                    .offset(y:-56).rotationEffect(.degrees(-140+Double(i)*7))
            }
            Circle().trim(from:0,to:280/360).stroke(.white.opacity(0.10),lineWidth:4)
                .rotationEffect(.degrees(130)).padding(11)
            Circle().trim(from:0,to:fraction*280/360).stroke(mint,style:StrokeStyle(lineWidth:4,lineCap:.round))
                .rotationEffect(.degrees(130)).padding(11)
            Circle().fill(LinearGradient(colors:[Color(white:0.32),Color(white:0.12)],startPoint:.top,endPoint:.bottom))
                .overlay(Circle().stroke(.white.opacity(0.23),lineWidth:1))
                .shadow(color:.black.opacity(0.55),radius:4,y:3).padding(17)
            Capsule().fill(mint).frame(width:4,height:18).offset(y:-32)
                .rotationEffect(.degrees(-140+fraction*280))
            Text("−80      0").font(.system(size:10,weight:.medium,design:.rounded))
                .foregroundStyle(.secondary).offset(y:52)
        }.frame(width:122,height:122).contentShape(Circle())
        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { drag in
            if anchor == nil {
                anchor = value
                scale = NSEvent.modifierFlags.contains(.shift) ? 0.025 : 0.2
            }
            set((anchor ?? value) - Double(drag.translation.height)*scale)
        }.onEnded { _ in anchor = nil })
        .accessibilityElement().accessibilityLabel("监听总音量")
        .accessibilityValue(String(format:"%.1f dB",value))
        .accessibilityAdjustableAction { direction in set(value + (direction == .increment ? 0.5 : -0.5)) }
        .help("上下拖动，按住 Shift 精调。最高 0 dB，保持各声道相对增益。")
    }
}
