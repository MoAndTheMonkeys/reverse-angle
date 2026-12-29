import Foundation

struct AudienceBasis:Equatable {
    enum Reason:String,CaseIterable {
        case cut="another cut",site="another site",dates="outside the dates",viewing="repeat viewings",unaligned="not aligned to this film",unsigned="no picture signature"
        case withdrawn="withdrawn",expired="keep period ended",damaged="damaged file",held="no keep period"
        func title(_ viewing:Viewing)->String {self == .viewing && viewing == .repeated ? "first viewings":rawValue}
        func detail(_ viewing:Viewing)->String {
            switch self {
            case .cut:return "Shown when you choose that cut."
            case .site:return "That site is switched off in the sidebar."
            case .dates:return "Screened before or after the dates you chose."
            case .viewing:return viewing == .first ? "The person had already seen a cut of this study.":"You are looking at repeat viewings."
            case .unaligned:return "That cut has not been matched to the open film."
            case .unsigned:return "The results do not say which picture was shown."
            case .withdrawn:return "Removed on request, and cannot be imported again."
            case .expired:return "Removed on the date agreed with the guest."
            case .damaged:return "The saved file cannot be read. Import it again."
            case .held:return "The file does not say how long it may be kept."
            }
        }
    }
    struct Row:Equatable {let reason:Reason;let count:Int}
    let imported,sessions,people,anonymous,conflicts:Int
    let viewing:Viewing
    let left:[Row]
    var counted:Int {people+anonymous}
    init(_ catalog:AudienceCatalog,sessions live:[StudioPackage],selection:AudienceSelection?,master:String?) {
        var out=[Reason:Int]()
        let open=Set(live.map(\.id)),seen=viewings(live)
        for receipt in catalog.receipts.values where !open.contains(receipt.id) {
            switch receipt.standing {
            case .withdrawn:out[.withdrawn,default:0]+=1
            case .expired:out[.expired,default:0]+=1
            case .stored:out[.damaged,default:0]+=1
            case .active(let p):out[p.retention==nil ? .held:.expired,default:0]+=1
            }
        }
        let chosen=selection.map{s in cohort(live,s){catalog.alignment($0,master:master)}.chosen.map(\.0)} ?? []
        let kept=Set(chosen.map(\.id))
        if let selection {
            for p in live where !kept.contains(p.id) {
                out[selection.refusal(p) ?? (seen[p.id] != selection.viewing ? .viewing:p.signature==nil ? .unsigned:.unaligned),default:0]+=1
            }
        }
        imported=catalog.receipts.count
        sessions=chosen.count
        people=Set(chosen.compactMap(\.person)).count
        anonymous=chosen.filter{$0.person==nil}.count
        conflicts=catalog.conflicts.count
        viewing=selection?.viewing ?? .first
        left=Reason.allCases.compactMap{r in out[r].map{Row(reason:r,count:$0)}}
    }
    static func some(_ n:Int,_ one:String,_ many:String)->String {"\(n) "+(n==1 ? one:many)}
    var who:String {
        let named=people>0 ? Self.some(people,"person","people"):nil,unnamed=anonymous>0 ? Self.some(anonymous,"anonymous session","anonymous sessions"):nil
        return [named,unnamed].compactMap{$0}.joined(separator:" and ")
    }
    var sentence:String {
        let all="\(imported) imported "+(imported==1 ? "session":"sessions")
        guard counted>0 else {return "Nobody counted of \(all)."}
        return who+" counted"+(sessions==counted ? " of \(all).":", in \(sessions) of \(all).")
    }
    func count(_ reason:Reason)->Int {left.first{$0.reason==reason}?.count ?? 0}
}
extension AudienceSelection {
    func refusal(_ p:StudioPackage)->AudienceBasis.Reason? {
        if p.cut != cut {return .cut}
        if !sites.isEmpty && !sites.contains(p.site) {return .site}
        return from.map{p.made<$0}==true || through.map{p.made>$0}==true ? .dates:nil
    }
}

enum AudienceGap:Equatable {
    case unmeasured(String),few(String),nothing(String)
    static let sides="Left to right only. Up and down did not pass, so whether they looked at the picture is not known."
    static let eyes="No viewer passed the eye checks, so where they looked is not known."
    var line:String {
        switch self {
        case .unmeasured(let why):return "Not measured. "+why
        case .few(let why):return "Too few people. "+why
        case .nothing(let what):return "Tested, nothing found. "+what
        }
    }
}
extension SharedReactions {
    func gap(_ movement:Movement)->AudienceGap? {
        let first=movement == .mouth
        switch state {
        case .repeats:return first ? .unmeasured("Shared movement is tested on first viewings only."):nil
        case .tooShort:return first ? .unmeasured("A film under \(ReactionRules.shortest/60) minutes is too short to test shared movement."):nil
        case .tooFew where !first:return nil
        case .tooFew where sessions<ReactionRules.minimum:return .few("\(sessions) in this view, and \(ReactionRules.minimum) are needed.")
        case .tooFew where viewers==0:return .unmeasured("No viewer’s face was visible long enough to test movement.")
        case .tooFew:return .few("\(viewers) of \(sessions) viewers had enough measured time, and \(ReactionRules.minimum) are needed.")
        case .tested:
            guard of(movement).isEmpty else {return nil}
            return .nothing((movement == .head ? "Head turns":"Mouth changes")+": \(viewers) viewers over \(reachable), and no moment stood out from chance.")
        }
    }
    func empty(_ movement:Movement)->String? {gap(movement)?.line}
    private var reachable:String {stamp(Double(measured))+" of the film’s "+stamp(Double(length))}
    var coverage:[String] {
        guard state == .tested else {return [empty(.mouth) ?? ""]}
        let usual=tested.filter{$0>=ReactionRules.minimum}.sorted()
        var out=["\(viewers) of \(sessions) viewers tested, over \(reachable)."]
        if sessions>viewers {out.append("\(sessions-viewers) left out of the test: under \(stamp(Double(rules.usable))) of clear movement.")}
        if !usual.isEmpty {out.append("Usually \(usual[usual.count/2]) are measured at any second. A viewer leaves the count while their face is unclear.")}
        return out
    }
}
extension AudienceSummary {
    private var eyeTime:String {"\(seconds.map(\.measured).max() ?? 0) viewers at most, over \(stamp(Double(measurable))) of the film’s \(stamp(Double(seconds.count)))"}
    private var blind:String {sided ? AudienceGap.sides:AudienceGap.eyes}
    var eyes:String {measured ? "Eye position measured for \(eyeTime).":blind}
    func gap(_ moments:[AudienceMoment])->AudienceGap? {
        if !measured {return .unmeasured(blind)}
        if measurable==0 {return .few("Fewer than \(minimum) viewers had a measured eye position at the same time.")}
        if measurable<Self.shortest {return .unmeasured("Eye position covers under \(Self.shortest) seconds of the film, too little to find drops.")}
        return moments.isEmpty ? .nothing("Eye position: \(eyeTime), and no drop well below the rest of the film."):nil
    }
    func eyeLine(_ moments:[AudienceMoment])->String? {gap(moments)?.line}
}
extension AudienceComparison {
    var gap:AudienceGap? {
        guard let first,let other else {return nil}
        if !first.measured || !other.measured {return .unmeasured(first.measured || other.measured ? "Only one of the cuts has measured eye positions.":first.sided || other.sided ? AudienceGap.sides:AudienceGap.eyes)}
        let known=seconds.compactMap(\.on)
        if known.isEmpty {return .few("No second has \(first.minimum) viewers with a measured eye position in both cuts.")}
        // Shown to a tenth of a point, so anything smaller reads as zero.
        return known.allSatisfy{abs($0)<0.0005} ? .nothing("On-picture share is the same in both cuts over \(stamp(Double(known.count)))."):nil
    }
}
