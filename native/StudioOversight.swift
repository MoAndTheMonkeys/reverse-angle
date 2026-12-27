#if os(macOS)
import SwiftUI

extension StudioView {
    var relink:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("MATCH CUTS TO THIS MASTER").labelStyle()
            ForEach(studio.pendingSignatures,id:\.self){sig in
                HStack {
                    Text(studio.carriers(sig)).monospacedDigit()
                    Spacer()
                    if studio.matching == sig {
                        ProgressView().controlSize(.small)
                        Button("Cancel"){studio.cancelMatch()}
                    } else {
                        Button("Match by sound"){studio.propose(sig)}.disabled(studio.matching != nil)
                    }
                }
            }
            if let p=studio.proposal {
                Text(String(format:"Proposed for %@…: %.0f%% of the cut covered · mean score %.2f · %d spans",String(p.source.prefix(12)),p.coverage*100,p.score,p.spans.count))
                if p.spans.count>1 {Text("The cut differs from the master. Each span keeps its own offset.").foregroundStyle(gold)}
                ForEach(Array(p.spans.enumerated()),id:\.offset){i,span in
                    Text(studio.clock.elapsed.code(at:span.source.lowerBound)+" to "+studio.clock.elapsed.code(at:span.source.upperBound)+" → master "+studio.clock.code(at:span.master)+String(format:" · offset %+.2f s · rate %.4f",p.offsets[i],span.rate)).monospacedDigit()
                }
                if p.withheld>0 {Text(String(format:"%.1f s matched more than one place and are withheld.",p.withheld)).foregroundStyle(.secondary)}
                if let gap=p.timecodeGap {Text(String(format:"Source and master timecode disagree with the sound match by up to %.2f s.",gap)).foregroundStyle(gap>0.5 ? gold : .secondary)}
                Toggle("Framing checked against the master (allows the overlay)",isOn:$framed)
                HStack {
                    TextField("Confirmed by",text:$confirmer).textFieldStyle(.roundedBorder)
                    Button("Confirm mapping"){studio.confirm(p,by:confirmer,picture:framed);framed=false}.disabled(confirmer.trimmingCharacters(in:.whitespaces).isEmpty)
                    Button("Discard"){studio.discard()}
                }
            }
        }.panel()
    }
    var individuals:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("SESSIONS · RESTRICTED").labelStyle()
            ForEach(studio.chosen) {p in
                HStack {
                    Text(String("\(p.id.uuidString.prefix(8)) · \(studio.label(p.site)) · \(p.made.formatted(date:.abbreviated,time:.shortened))\(p.complete ? "":" · incomplete")")).monospacedDigit()
                    Spacer()
                    Button("Withdraw",role:.destructive){withdrawal=p.id}
                }
            }
        }.panel()
    }
}
#endif
