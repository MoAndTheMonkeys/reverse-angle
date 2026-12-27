import Foundation

@main enum NameChecks {
    static func main() throws {
        setvbuf(stdout,nil,_IONBF,0)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true),file=folder.appendingPathComponent("catalog.json")
        let now=Date(timeIntervalSince1970:1_800_000_000)
        var failures=[String]()
        func check(_ ok:Bool,_ message:String) {if !ok {failures.append(message)}}
        func session(_ study:String,_ cut:String,_ site:String)->StudioPackage {
            StudioPackage(id:UUID(),study:StudioPackage.code(study:study),cut:StudioPackage.code(study:study,cut:cut),site:StudioPackage.code(study:study,site:site),
                made:now,duration:2,complete:true,bins:[StudioBin(second:0,span:1,unknown:1),StudioBin(second:1,span:1,unknown:1)],retention:.indefinite)
        }
        let study=StudioPackage.code(study:"DEMO"),cut=StudioPackage.code(study:"DEMO",cut:"Director v3"),second=StudioPackage.code(study:"DEMO",cut:"Director v4"),site=StudioPackage.code(study:"DEMO",site:"Lisbon")
        var old=AudienceCatalog()
        for p in [session("DEMO","Director v3","Lisbon"),session("DEMO","Director v4","Lisbon")] {_=try old.take(p,at:now)}
        let bytes=try JSONEncoder().encode(old),keys=try JSONSerialization.jsonObject(with:bytes) as! [String:Any]
        check(keys["names"]==nil && keys["matched"]==nil,"a catalog without names stores none")
        try bytes.write(to:file)
        var library=try AudienceLibrary(file:file,now:now)
        check(library.catalog.sessions.count==2,"a catalog saved before names opens")
        check(library.catalog.label(cut)=="Cut "+cut.prefix(8) && library.catalog.label(site)=="Site "+site.prefix(8) && library.catalog.label(study)=="Study "+study.prefix(8),"an unnamed code says what it is: \(library.catalog.label(cut))")
        check(library.catalog.label("Cut A")=="Cut A","a plain name is shown as it is")

        check(library.catalog.recognise(cut,"Director v3",study:nil)==nil,"a cut needs its study to be confirmed")
        check(library.catalog.recognise(cut,"Director v9",study:"DEMO")==nil && library.catalog.recognise(cut,"Director v3",study:"Other")==nil,"wrong words are not confirmed")
        check(library.catalog.recognise(cut," Director v3 ",study:" DEMO ")=="Director v3","the words the device used are confirmed")
        check(library.catalog.recognise(cut,"director V3",study:"demo")==nil && library.catalog.recognise(study,"demo",study:nil)=="DEMO","capitals are tried, never invented")

        check(try library.name(second,"Festival version") == .own,"any other label is the studio's own")
        check(library.catalog.label(second)=="Festival version" && !library.catalog.confirmed(second) && library.catalog.cite(second)=="Festival version (studio's own name)","an own label is marked")
        check(try library.name(cut,"festival version") == .taken && library.catalog.names?[cut]==nil,"two cuts cannot share an own label")
        check(try library.name(cut,"Director v3",study:"DEMO") == .matched,"a match is confirmed")
        check(library.catalog.confirmed(cut) && library.catalog.cite(cut)=="Director v3","a confirmed name stands alone")
        check(library.catalog.label(study)=="DEMO" && library.catalog.confirmed(study),"a confirmed cut also names its study")
        check(library.catalog.recognise(site,"Lisbon",study:nil)=="Lisbon","a known study is used without asking again")

        let reopened=try AudienceLibrary(file:file,now:now)
        check(reopened.catalog.names==library.catalog.names && reopened.catalog.confirmed(cut) && !reopened.catalog.confirmed(second),"names survive reopening")
        check(reopened.catalog.sessions.count==2,"naming leaves the sessions alone")
        library=reopened
        check(try library.name(cut,"") == .cleared && !library.catalog.confirmed(cut) && library.catalog.label(cut)=="Cut "+cut.prefix(8),"a name can be removed")

        var early=AudienceCatalog()
        for p in [session("Winter","Cut 2","Madrid")] {_=try early.take(p,at:now)}
        let next=folder.appendingPathComponent("early.json"),winter=StudioPackage.code(study:"Winter",cut:"Cut 2")
        try JSONEncoder().encode(early).write(to:next)
        var later=try AudienceLibrary(file:next,now:now)
        check(try later.name(winter,"Cut 2") == .own,"a right name without its study is still the studio's own")
        check(try later.name(StudioPackage.code(study:"Winter"),"Winter") == .matched && later.catalog.confirmed(winter),"learning the study confirms names typed earlier")
        for f in failures {print("FAIL",f)}
        precondition(failures.isEmpty,"\(failures.count) name checks failed")
        print("PASS names confirm, stay marked, survive reopening and leave old catalogs readable")
    }
}
