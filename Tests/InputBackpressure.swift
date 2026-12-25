// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Foundation

func check(_ condition: @autoclosure ()->Bool, _ message:String) {
    guard condition() else { fatalError("FAIL: "+message) }
}
func u16(_ d:Data,_ n:Int)->UInt16 { UInt16(d[n]) | UInt16(d[n+1])<<8 }
func u32(_ d:Data,_ n:Int)->UInt32 { UInt32(d[n]) | UInt32(d[n+1])<<8 | UInt32(d[n+2])<<16 | UInt32(d[n+3])<<24 }
func wheelSum(_ packets:[Data],_ offset:Int)->Double {
    packets.filter{$0[0]==4}.reduce(0){$0+Double(Float(bitPattern:u32($1,offset)))}
}
final class FakeLink {
    var open=true
    var reliable=0
    var mouse=0
    var maxQueued=0
    var failures=0
    var history:[(Data,Bool)]=[]
    var packets:[Data] { history.map{$0.0} }
    var ops:[UInt8] { packets.map{$0[0]} }
    func connect(_ input:Input) {
        input.send={ [weak self] data,hover in
            guard let self, self.open else { return false }
            if hover { self.mouse += data.count } else { self.reliable += data.count }
            self.maxQueued=max(self.maxQueued,self.mouse+self.reliable)
            self.history.append((data,hover))
            return true
        }
        input.failure={ [weak self] in self?.failures += 1 }
        #if CANDIDATE
        input.continuousWritable={ [weak self] hover in
            guard let self, self.open else { return false }
            return self.reliable==0 && (!hover || self.mouse==0)
        }
        #endif
        input.enabled=true
    }
    func drain(_ i:Input) {
        reliable=0; mouse=0
        #if CANDIDATE
        i.drainPending()
        #endif
    }
}
@main struct Tests {
    static func main() {
        let n=1000
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            i.pointer(2,(0,0))
            for k in 1...n { i.pointer(1,(UInt16(k),UInt16(k*2))) }
            i.pointer(3,(UInt16(n),UInt16(n*2)))
            print("DRAG STORM: \(n) moves; admitted packets \(q.packets.count); peak queued bytes (frozen fake link) \(q.maxQueued)")
            #if CANDIDATE
            check(q.ops == [2,1,3],"down/latest move/up order")
            check(q.packets.map{$0.count} == [11,10,11],"exact wire lengths")
            check(u16(q.packets[1],2)==UInt16(n) && u16(q.packets[1],4)==UInt16(n*2),"latest drag position")
            check([u32(q.packets[0],7),u32(q.packets[1],6),u32(q.packets[2],7)] == [1,2,3],"strictly increasing wire seq")
            #endif
            check(i.buttons.isEmpty && i.keysDown.isEmpty,"no stuck button after drag")
            i.enabled=false
        }
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            q.reliable=1
            for _ in 0..<n { i.scroll((200,200),0.25,-0.125) }
            q.drain(i)
            print("SCROLL STORM: \(n) events; admitted packets \(q.packets.count); peak queued bytes \(q.maxQueued); totals \(wheelSum(q.packets,7)), \(wheelSum(q.packets,11))")
            check(wheelSum(q.packets,7)==250 && wheelSum(q.packets,11) == -125,"no net scroll loss")
            #if CANDIDATE
            check(q.ops == [4],"wheel aggregated into one")
            #endif
            i.enabled=false
        }
        #if CANDIDATE
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            q.reliable=4
            for _ in 0..<300 {i.scroll((100,100),55,-49)}
            i.key(0,down:true); i.key(0,down:false)
            check(wheelSum(q.packets,7)==16500 && wheelSum(q.packets,11) == -14700,"wheel over host clamp not truncated")
            check(q.ops.last==6 && q.ops.dropLast(2).allSatisfy{$0==4},"large wheel distance before key")
            check(q.packets.filter{$0[0]==4}.allSatisfy{abs(Float(bitPattern:u32($0,7)))<=10000 && abs(Float(bitPattern:u32($0,11)))<=10000},"no clipped aggregate wire packet")
            i.enabled=false
        }
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            i.pointer(2,(10,10)); i.pointer(1,(20,20)); i.pointer(1,(30,30))
            i.scroll((30,30),1,2); i.scroll((30,30),3,4)
            i.key(56,down:true); i.key(56,down:false)
            i.pointer(1,(50,50)); i.pointer(3,(50,50))
            check(q.ops == [2,1,4,5,6,1,3],"drag, wheel, modifier and release ordering")
            check(wheelSum(q.packets,7)==4 && wheelSum(q.packets,11)==6,"wheel delta before modifier changes")
            check(q.packets[3][1]==1 && q.packets[4][1]==0 && q.packets[5][1]==0,"correct modifier state at barrier")
            check(i.buttons.isEmpty && i.keysDown.isEmpty,"all edges released")
            i.enabled=false
        }
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            q.mouse=1
            for k in 1...100 {i.pointer(1,(UInt16(k),80))}
            check(q.history.isEmpty,"congested hover held locally")
            q.drain(i)
            check(q.history.count==1 && q.history[0].1,"latest hover uses lossy channel")
            check(u16(q.packets[0],2)==100,"hover final coordinate")
            i.key(0,down:true); i.key(0,down:false)
            check(q.ops == [1,1,5,6] && !q.history[1].1,"reliable pointer barrier before coordinate-free key")
            check(u32(q.packets[1],6)>u32(q.packets[0],6),"reliable move newer than lossy hover")
            i.enabled=false
        }
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            q.reliable=20
            i.pointer(1,(100,110)); i.pointer(1,(125,130))
            RunLoop.main.run(until:Date().addingTimeInterval(0.070))
            check(q.packets.isEmpty,"settle does not queue behind reliable backlog")
            q.drain(i)
            check(q.ops == [1] && !q.history[0].1,"settle sent reliably on drain")
            check(u16(q.packets[0],2)==125,"settle retains latest location")
            i.enabled=false
        }
        do {
            let a=Input(),b=Input(),qa=FakeLink(),qb=FakeLink()
            qa.connect(a);qb.connect(b);b.enabled=false
            for k in 0..<100 {
                let active=k%2==0 ? a:b, inactive=k%2==0 ? b:a
                inactive.enabled=false;active.enabled=true
                active.mapTabs=true
                check(active.shortcut(48,flags:.command),"app switch synthesized")
                active.pointer(2,(10,10)); active.pointer(1,(20,20))
                active.scroll((20,20),0.5,-1)
                active.enabled=false
                check(active.keysDown.isEmpty && active.buttons.isEmpty,"focus transition releases keys/buttons")
            }
            let oldA=qa.history.count,oldB=qb.history.count
            RunLoop.main.run(until:Date().addingTimeInterval(0.070))
            qa.drain(a);qb.drain(b)
            check(qa.history.count==oldA && qb.history.count==oldB,"stale deferred motion cannot leak across focus transitions")
            for q in [qa,qb] {
                var held=Set<String>(),buttons=Set<UInt8>()
                for p in q.packets {
                    switch p[0] {
                    case 5: held.insert(String(decoding:p.dropFirst(4),as:UTF8.self))
                    case 6: held.remove(String(decoding:p.dropFirst(4),as:UTF8.self))
                    case 2: buttons.insert(p[2])
                    case 3: buttons.remove(p[2])
                    default:break
                    }
                }
                check(held.isEmpty && buttons.isEmpty,"wire edges also released after 50 focus cycles")
                check(wheelSum(q.packets,7)==25 && wheelSum(q.packets,11) == -50,"scroll conserved during focus rotation")
            }
        }
        do {
            let i=Input(),q=FakeLink();q.connect(i)
            i.key(56,down:true);i.pointer(2,(10,10));i.pointer(1,(20,20));i.scroll((20,20),0,1)
            q.open=false
            i.releaseAll();i.enabled=false;i.send=nil
            check(i.keysDown.isEmpty && i.buttons.isEmpty && q.failures>0,"disconnected local state clears on failed delivery")
            let next=FakeLink();next.connect(i)
            RunLoop.main.run(until:Date().addingTimeInterval(0.070))
            next.drain(i)
            check(next.history.isEmpty,"disconnected pending packets not replayed to new peer")
            i.key(0,down:true);i.key(0,down:false); i.enabled=false
            check(next.ops == [5,6],"new peer clean input edges")
        }
        print("PASS: wire lengths and seq, drag storm, wheel aggregate and clamp, ordering, hover fallback/settle, 100 focus rotations and disconnect/re-arm")
        #else
        print("BASELINE: identical fake backlog model, no real network")
        #endif
    }
}
