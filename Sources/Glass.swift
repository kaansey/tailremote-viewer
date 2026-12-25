// SPDX-License-Identifier: AGPL-3.0
import SwiftUI
import AppKit

// Reusable UI surfaces: the video canvas is deliberately not wrapped in effects.
struct WorkspaceSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if reduceTransparency {
            content.background(Color(nsColor:.controlBackgroundColor), in:shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.13)))
        } else if #available(macOS 26, *) {
            content
                .background {
                    ZStack {
                        shape.fill(Color(nsColor:.controlBackgroundColor).opacity(scheme == .dark ? 0.85 : 0.96))
                        Color.clear.glassEffect(.regular,in:shape)
                    }.allowsHitTesting(false)
                }
                .overlay(shape.strokeBorder(.primary.opacity(scheme == .dark ? 0.12 : 0.08)).allowsHitTesting(false))
        } else {
            content.background(.regularMaterial, in:shape)
                .overlay(shape.strokeBorder(.primary.opacity(scheme == .dark ? 0.13 : 0.075)))
        }
    }
}

struct WorkspaceBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body: some View {
        ZStack {
            Color(nsColor:.windowBackgroundColor)
            if !reduced {
                LinearGradient(colors:[.indigo.opacity(scheme == .dark ? 0.11 : 0.045),.clear,
                                       .teal.opacity(scheme == .dark ? 0.07 : 0.06)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// A pair of overlapping terminals, used as the app's silhouette at every size.
struct RelayMark: View {
    let size:CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:size*0.25,style:.continuous)
                .fill(LinearGradient(colors:[Color(red:0.11,green:0.18,blue:0.27),
                    Color(red:0.12,green:0.34,blue:0.39)], startPoint:.topLeading,endPoint:.bottomTrailing))
            Canvas { ctx,s in
                let t=s.width
                let a=CGRect(x:t*0.17,y:t*0.24,width:t*0.47,height:t*0.35)
                let b=CGRect(x:t*0.37,y:t*0.42,width:t*0.47,height:t*0.35)
                ctx.stroke(Path(roundedRect:a,cornerRadius:t*0.06),with:.color(.white.opacity(0.82)),lineWidth:t*0.044)
                ctx.fill(Path(roundedRect:b,cornerRadius:t*0.06),with:.color(Color(red:0.13,green:0.29,blue:0.35)))
                ctx.stroke(Path(roundedRect:b,cornerRadius:t*0.06),with:.color(Color(red:0.61,green:0.94,blue:0.84)),lineWidth:t*0.044)
                var cursor=Path(); cursor.move(to:CGPoint(x:t*0.46,y:t*0.58)); cursor.addLine(to:CGPoint(x:t*0.51,y:t*0.61)); cursor.addLine(to:CGPoint(x:t*0.46,y:t*0.65))
                ctx.stroke(cursor,with:.color(.white),style:StrokeStyle(lineWidth:t*0.026,lineCap:.round,lineJoin:.round))
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct TinyHeading: View {
    let text:String
    var body: some View { Text(text).font(.system(size:10,weight:.bold)).tracking(1.35)
            .foregroundStyle(.secondary) }
}

struct HostGlyph: View {
    let symbol:String
    var size:CGFloat = 51
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Image(systemName:symbol).font(.system(size:size*0.46,weight:.medium))
            .foregroundStyle(scheme == .dark ? Color(red:0.65,green:0.91,blue:0.83) : Color(red:0.11,green:0.34,blue:0.36))
            .frame(width:size,height:size)
            .background(LinearGradient(colors:[.teal.opacity(0.17),.cyan.opacity(0.07)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing),
                        in:RoundedRectangle(cornerRadius:size*0.29,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:size*0.29,style:.continuous).strokeBorder(.teal.opacity(0.22)))
            .accessibilityHidden(true)
    }
}

struct AccentButton: ViewModifier {
    func body(content:Content) -> some View { content.buttonStyle(LinkActionButton()) }
}

private struct LinkActionButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) var differentiate
    func makeBody(configuration:Configuration) -> some View {
        let fill = scheme == .dark ? Color(red:0.52,green:0.85,blue:0.80) : Color(red:0.09,green:0.36,blue:0.38)
        let ink = scheme == .dark ? Color(red:0.05,green:0.17,blue:0.17) : Color.white
        configuration.label.fontWeight(.semibold).padding(.horizontal,15).padding(.vertical,8)
            .foregroundStyle(ink)
            .background(fill.opacity(configuration.isPressed ? 0.83 : 1),in:Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(differentiate ? 0.65 : 0.12)))
            .contentShape(Capsule()).opacity(enabled ? 1 : 0.48)
    }
}

struct SelectionRow<Content:View>:View {
    let icon:String
    let label:String
    @ViewBuilder let content:Content
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:icon).font(.system(size:13,weight:.medium)).frame(width:18)
                .foregroundStyle(.secondary).accessibilityHidden(true)
            Text(label).font(.system(size:13,weight:.medium)).layoutPriority(1)
            Spacer(minLength:6)
            content.labelsHidden().pickerStyle(.menu).controlSize(.regular).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:206,alignment:.trailing)
        }.padding(.horizontal,15).frame(minHeight:38)
    }
}


/// Static artwork confined to the identity card. It is not a connection/quality indicator.
struct DeviceIdentityCard: ViewModifier {
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var reduced
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:20,style:.continuous)
        content.padding(17).background {
            ZStack {
                shape.fill(LinearGradient(colors:scheme == .dark
                     ? [Color(red:0.14,green:0.21,blue:0.25),Color(red:0.095,green:0.15,blue:0.20)]
                     : [Color(red:0.91,green:0.96,blue:0.96),Color(red:0.93,green:0.95,blue:0.98)],
                     startPoint:.leading,endPoint:.trailing))
                if !reduced {
                    Canvas { ctx,size in
                        let w=size.width,h=size.height
                        for i in 0..<8 {
                            let s=CGFloat(i)*9
                            var curve=Path(); curve.move(to:CGPoint(x:w-140+s,y:h+5))
                            curve.addQuadCurve(to:CGPoint(x:w+8,y:-32+s),
                                  control:CGPoint(x:w-63+s,y:h*0.12))
                            ctx.stroke(curve,with:.color(.teal.opacity(0.10)),lineWidth:1)
                        }
                    }.clipShape(shape)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(shape.strokeBorder(.teal.opacity(0.18)).allowsHitTesting(false))
    }
}
