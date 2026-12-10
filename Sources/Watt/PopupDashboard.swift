import SwiftUI
import Charts
import WattEnergyProtocol

// The dashboard reads the same recorded samples as Process Explorer.
struct PopupDashboard:View {
    let frame:Frame
    let frames:[Frame]
    @ObservedObject var layout:PopupLayoutSettings
    var tileSide:CGFloat=160
    var editingLayout:Bool=false
    var onSelect:((PopupItemID)->Void)?=nil
    @State private var targeted:PopupItemID?
    @State private var insertionTargeted:Int?
    @State private var hovered:PopupItemID?
    static let spacing:CGFloat=12
    private var physical:Double {Double(ProcessInfo.processInfo.physicalMemory)}
    private var fullWidth:CGFloat {layout.contentWidth(tileSide:tileSide,spacing:Self.spacing)}
    private var networkCeiling:Double {max(1,frames.map {max($0.download,$0.upload)}.max() ?? 1)}
    private var busiestCPUName:String? {
        frame.processes.lazy.filter {process in process.cpu.map {$0.isFinite && $0>=0} ?? false}.max {($0.cpu ?? 0)<($1.cpu ?? 0)}?.name
    }

    var body:some View {
        VStack(alignment:.leading,spacing:Self.spacing) {
            if layout.rows.isEmpty {
                if editingLayout {insertionTarget(index:0,width:fullWidth,height:tileSide,title:"Drop a tile here")}
                else {Text("No popup tiles enabled. Choose tiles in Preferences → Popup layout.").font(.system(size:12)).foregroundStyle(.secondary).frame(width:fullWidth,alignment:.leading).padding(.vertical,24)}
            }
            ForEach(layout.rows) {row in
                HStack(alignment:.top,spacing:Self.spacing) {
                    ForEach(row.entries) {entry in
                        tileCell(entry)
                    }
                    if row.entries.count<layout.columnCount && row.entries.allSatisfy({$0.span == .square}) {
                        if editingLayout,let last=row.entries.last,let index=layout.visibleEntries.firstIndex(where:{$0.id==last.id}) {
                            insertionTarget(index:index+1,width:tileSide,height:tileSide,title:"Drop tile")
                        }
                        Spacer(minLength:0)
                    }
                }.frame(width:fullWidth,alignment:.leading).id(row.id)
            }
            if editingLayout && !layout.rows.isEmpty {insertionTarget(index:layout.visibleEntries.count,width:fullWidth,height:50,title:"Drop here to add at the end")}
        }.scrollTargetLayout().frame(width:fullWidth,alignment:.leading)
    }
    @ViewBuilder private func tileCell(_ entry:PopupLayoutEntry)->some View {
        if editingLayout {
            tileContent(entry)
                .overlay(alignment:.topTrailing) {Image(systemName:"line.3.horizontal").font(.system(size:8)).foregroundStyle(.tertiary).padding(8)}
                .draggable(entry.id.rawValue)
                .dropDestination(for:String.self) {items,_ in
                    guard let raw=items.first,let id=PopupItemID(rawValue:raw),id != entry.id else {return false}
                    layout.place(id,atPositionOf:entry.id);return true
                } isTargeted:{targeted=$0 ? entry.id : nil}
                .contextMenu {
                    Button("Square tile") {layout.setSpan(.square,for:entry.id)}.disabled(entry.span == .square)
                    Button("Full-width tile") {layout.setSpan(.fullWidth,for:entry.id)}.disabled(entry.span == .fullWidth)
                    Divider()
                    Button("Move earlier") {layout.moveVisible(entry.id,by:-1)}
                    Button("Move later") {layout.moveVisible(entry.id,by:1)}
                    Divider()
                    Button("Remove tile",role:.destructive) {layout.setVisible(false,for:entry.id)}
                }
                .focusable()
                .onMoveCommand {direction in
                    switch direction {case .left,.up:layout.moveVisible(entry.id,by:-1);case .right,.down:layout.moveVisible(entry.id,by:1);default:break}
                }
                .onDeleteCommand {layout.setVisible(false,for:entry.id)}
                .accessibilityAction(named:Text("Remove tile")) {layout.setVisible(false,for:entry.id)}
                .accessibilityAction(named:Text("Move earlier")) {layout.moveVisible(entry.id,by:-1)}
                .accessibilityAction(named:Text("Move later")) {layout.moveVisible(entry.id,by:1)}
        } else {
            Button {onSelect?(layout.detailItem(for:entry.id))} label: {
                tileContent(entry)
                    .overlay(alignment:.topTrailing) {
                        Image(systemName:"chevron.right").font(.system(size:8,weight:.medium))
                            .foregroundStyle(.secondary).opacity(hovered == entry.id ? 0.8 : 0.35).padding(12)
                    }
            }.buttonStyle(.plain)
                .onHover {hovered=$0 ? entry.id : nil}
                .accessibilityElement(children:.ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(entry.id.title), \(accessibilityValue(for:entry.id))")
                .accessibilityHint("Show \(entry.id.category.title.lowercased()) details")
                .accessibilityIdentifier("popup.tile.\(entry.id.rawValue)")
        }
    }
    private func insertionTarget(index:Int,width:CGFloat,height:CGFloat,title:String)->some View {
        Image(systemName:"plus").font(.system(size:13,weight:.light)).foregroundStyle(.tertiary)
            .frame(width:width,height:height)
            .background(insertionTargeted == index ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.015),in:RoundedRectangle(cornerRadius:12))
            .overlay {RoundedRectangle(cornerRadius:12).strokeBorder(insertionTargeted == index ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.14),style:StrokeStyle(lineWidth:1,dash:[4,4]))}
            .contentShape(RoundedRectangle(cornerRadius:12))
            .dropDestination(for:String.self) {items,_ in
                guard let raw=items.first,let id=PopupItemID(rawValue:raw) else {return false}
                layout.place(id,atVisibleIndex:index);return true
            } isTargeted:{insertionTargeted=$0 ? index : nil}
            .help(title)
            .accessibilityLabel(Text(title))
            .accessibilityIdentifier("popup.layout.insert.\(index)")
    }
    private func tileContent(_ entry:PopupLayoutEntry)->some View {
        tile(entry.id).padding(12)
            .frame(width:entry.span == .fullWidth ? fullWidth : tileSide,height:tileSide,alignment:.topLeading)
            .background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:13))
            .overlay {RoundedRectangle(cornerRadius:13).strokeBorder(targeted == entry.id ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.055),lineWidth:targeted == entry.id ? 1.5 : 0.5)}
            .contentShape(RoundedRectangle(cornerRadius:13))
            .accessibilityIdentifier("popup.tile.\(entry.id.rawValue)")
    }
    @ViewBuilder private func tile(_ id:PopupItemID)->some View {
        switch id {
        case .cpu:
            metricTile(title:"CPU",text:String(format:"%.0f",frame.cpu),unit:"%",caption:busiestCPUName.map {"Top: \($0)"} ?? "Machine capacity",color:.mint,ceiling:100,value:{$0.cpu})
                .help("Total machine CPU usage. Process rankings use 100% for one logical CPU and are available in details.")
        case .memory:
            metricTile(title:"MEMORY",text:String(format:"%.0f",Double(frame.memory)/physical*100),unit:"%",caption:"\(bytes(frame.memory)) of \(bytes(UInt64(physical)))",color:.purple,ceiling:100,value:{Double($0.memory)/physical*100})
                .help("Used RAM excludes reclaimable cache. This percentage is not memory pressure.")
        case .network:
            pairedTile(title:"NETWORK",first:frame.download,second:frame.upload,firstLabel:"↓",secondLabel:"↑",firstColor:.cyan,secondColor:.orange,caption:nil,ceiling:networkCeiling,firstValue:{$0.download},secondValue:{$0.upload})
                .help("Physical-interface download and upload rates over the measured interval. Both traces use the same scale.")
        case .diskActivity:
            pairedTile(title:"DISK ACTIVITY",first:popupDiskRate(frame,read:true),second:popupDiskRate(frame,read:false),firstLabel:"R",secondLabel:"W",firstColor:.cyan,secondColor:.purple,caption:"Observed process I/O",ceiling:nil,firstValue:{popupDiskRate($0,read:true)},secondValue:{popupDiskRate($0,read:false)})
                .help("Observed process read and write counter deltas divided by the actual sample interval. These are partial process totals, not disk-device throughput.")
        case .energy:
            energySummaryTile
        case .fanSpeed:
            let rpm=frame.hardware?.fastestFanRPM
            metricTile(title:"FAN SPEED",text:rpm.map {String(format:"%.0f",$0)} ?? "—",unit:rpm == nil ? "" : "RPM",
                       caption:frame.hardware?.fanCaption ?? "Sensor unavailable",color:.cyan,ceiling:nil,value:{$0.hardware?.fastestFanRPM})
        case .thermals:
            let temperature=frame.hardware?.cpuCelsius
            let pressure=frame.hardware?.thermalPressure?.label
            metricTile(title:"CPU TEMPERATURE",text:temperature.map {String(format:"%.0f",$0)} ?? "—",unit:temperature == nil ? "" : "°C",
                       caption:pressure.map {"Thermal pressure: \($0)"} ?? "Thermal pressure unavailable",color:.orange,ceiling:nil,value:{$0.hardware?.cpuCelsius})
                .help("Open Thermals to browse all discovered temperature sensors and their recorded history.")
        case .download:
            metricTile(title:"↓ DOWNLOAD",text:compactNetworkRate(frame.download),unit:"/s",caption:"Shared network scale",color:.cyan,ceiling:networkCeiling,value:{$0.download})
        case .upload:
            metricTile(title:"↑ UPLOAD",text:compactNetworkRate(frame.upload),unit:"/s",caption:"Shared network scale",color:.orange,ceiling:networkCeiling,value:{$0.upload})
        case .batteryFlow:
            metricTile(title:"BATTERY FLOW",text:batteryText,unit:"W",caption:batteryCaption,color:.yellow,ceiling:nil,value:{frame in guard let power=frame.power,power.hasUsableCurrent else {return nil};return abs(power.watts)})
                .help("Estimated battery electrical flow. This is not total system power on AC. Charging and discharging history remain separate.")
        case .cpuProcesses: processTile(energy:false)
        case .processCPUPower: processTile(energy:true)
        case .applicationCPUPower: applicationPowerTile
        case .energyImpact: energyImpactTile
        case .diskRead: diskTile(read:true)
        case .diskWrite: diskTile(read:false)
        case .memoryDetail:
            VStack(alignment:.leading,spacing:6) {
                heading("MEMORY DETAILS",color:.purple)
                HStack {Text("Compressed");Spacer(minLength:0);Text(bytes(frame.compressed)).monospacedDigit()}.font(.system(size:11))
                PopupSpark(frames:frames,color:.purple,ceiling:nil,value:{Double($0.compressed)}).frame(maxHeight:.infinity)
                HStack {Text("Swap");Spacer(minLength:0);Text(bytes(frame.swap)).monospacedDigit()}.font(.system(size:11))
                Text("Compression ≠ pressure").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
    @ViewBuilder private var energySummaryTile:some View {
        if layout.energySummary == "Energy Impact" {
            let leading=popupLeadingEnergyImpact(frame)
            VStack(alignment:.leading,spacing:6) {
                heading("ENERGY IMPACT",color:.orange)
                Text(leading.map {String(format:"%.1f",$0.impact)} ?? "—")
                    .font(.system(size:28,weight:.medium,design:.rounded)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                PopupImpactSpark(frames:frames,processID:leading?.process.id).frame(maxHeight:.infinity)
                Text(leading?.process.name ?? "Unavailable").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
            }.help("Leading process's Apple-derived unitless Energy Impact score and its own recorded capture history. This is not watts or an application-total score.")
        } else {
            metricTile(title:"CPU POWER",text:popupCPUPower(frame).map {String(format:"%.1f",$0)} ?? "—",unit:"W",caption:"Observed · estimate",color:.pink,ceiling:nil,value:popupCPUPower)
                .help("Sum of available process CPU-power estimates. Missing energy remains unavailable. This excludes GPU and whole-device power; Energy Impact is a separate unitless view in details.")
        }
    }
    private var batteryText:String {
        guard let power=frame.power,power.hasUsableCurrent else {return "—"}
        return String(format:"%.1f",abs(power.watts))
    }
    private var batteryCaption:String {
        guard let power=frame.power,power.hasUsableCurrent else {return "Sensor unavailable"}
        if power.watts < -0.05 {return "Discharging · estimate"}
        if power.watts > 0.05 {return "Charging · estimate"}
        return "External power · estimate"
    }
    private func metricTile(title:String,text:String,unit:String,caption:String,color:Color,ceiling:Double?,value:@escaping(Frame)->Double?)->some View {
        VStack(alignment:.leading,spacing:6) {
            heading(title,color:color)
            HStack(alignment:.firstTextBaseline,spacing:2) {
                Text(text).font(.system(size:28,weight:.medium,design:.rounded)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                Text(unit).font(.system(size:12)).foregroundStyle(.secondary)
            }
            PopupSpark(frames:frames,color:color,ceiling:ceiling,value:value).frame(maxHeight:.infinity)
            Text(caption).font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
    private func pairedTile(title:String,first:Double?,second:Double?,firstLabel:String,secondLabel:String,firstColor:Color,secondColor:Color,caption:String?,ceiling:Double?,firstValue:@escaping(Frame)->Double?,secondValue:@escaping(Frame)->Double?)->some View {
        VStack(alignment:.leading,spacing:5) {
            heading(title,color:firstColor)
            VStack(alignment:.leading,spacing:2) {
                rateRow(first,label:firstLabel,color:firstColor)
                rateRow(second,label:secondLabel,color:secondColor)
            }
            PopupPairedSpark(frames:frames,firstColor:firstColor,secondColor:secondColor,ceiling:ceiling,firstValue:firstValue,secondValue:secondValue).frame(maxHeight:.infinity)
            if let caption {Text(caption).font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)}
            else {
                HStack(spacing:10) {
                    rateLegend("Down",color:firstColor)
                    rateLegend("Up",color:secondColor)
                }
            }
        }
    }
    private func rateRow(_ rate:Double?,label:String,color:Color)->some View {
        let formatted=popupRateValue(rate)
        return HStack(alignment:.firstTextBaseline,spacing:4) {
            Text(label).font(.system(size:label == "R" || label == "W" ? 9 : 14,weight:.medium)).foregroundStyle(color).frame(width:12,alignment:.leading)
            Text(formatted.value).font(.system(size:22,weight:.medium,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(formatted.unit).font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    private func rateLegend(_ title:String,color:Color)->some View {
        HStack(spacing:3) {Rectangle().fill(color).frame(width:7,height:1.5);Text(title)}.font(.system(size:8)).foregroundStyle(.secondary)
    }
    private func accessibilityValue(for id:PopupItemID)->String {
        if id == .memoryDetail {return "Compressed \(bytes(frame.compressed)), swap \(bytes(frame.swap))"}
        if id == .energyImpact || (id == .energy && layout.energySummary == "Energy Impact") {
            return popupLeadingEnergyImpact(frame).map {String(format:"%@, %.1f unitless Energy Impact",$0.process.name,$0.impact)} ?? "Energy Impact unavailable"
        }
        if id == .cpuProcesses {return busiestCPUName.map {"Busiest process \($0), per-core CPU percentages"} ?? "Process CPU unavailable"}
        switch id.category {
        case .cpu:return String(format:"%.0f percent of machine capacity",frame.cpu)
        case .memory:return "\(bytes(frame.memory)) used of \(bytes(UInt64(physical)))"
        case .network:return "Download \(popupRateValue(frame.download).description), upload \(popupRateValue(frame.upload).description)"
        case .diskActivity:return "Process reads \(popupRateValue(popupDiskRate(frame,read:true)).description), writes \(popupRateValue(popupDiskRate(frame,read:false)).description)"
        case .energy:return popupCPUPower(frame).map {String(format:"%.1f estimated CPU watts",$0)} ?? "CPU power unavailable"
        case .batteryFlow:return frame.power?.hasUsableCurrent == true ? "\(batteryText) watts, \(batteryCaption)" : "Battery flow unavailable"
        case .fanSpeed:
            let caption=frame.hardware?.fanCaption ?? "Sensor unavailable"
            return frame.hardware?.fastestFanRPM.map {String(format:"%.0f RPM, %@",$0,caption)} ?? caption
        case .thermals:
            let temperature=frame.hardware?.cpuCelsius.map {String(format:"%.0f degrees Celsius",$0)} ?? "Temperature unavailable"
            let pressure=frame.hardware?.thermalPressure?.label ?? "unavailable"
            return "\(temperature), thermal pressure \(pressure)"
        default:return "Open metric details"
        }
    }
    private func diskTile(read:Bool)->some View {
        let rate=popupDiskRate(frame,read:read)
        return metricTile(title:read ? "PROCESS READS" : "PROCESS WRITES",text:rate.map(compactNetworkRate) ?? "—",unit:"/s",caption:"Observed process I/O",color:read ? .blue : .indigo,ceiling:nil,value:{popupDiskRate($0,read:read)})
            .help("Sum of available process counter deltas divided by the actual sample interval. This is not a complete disk-device total; inaccessible processes are omitted.")
    }
    private func processTile(energy:Bool)->some View {
        let values=frame.processes.compactMap {process->(ProcessRow,Double)? in
            let value=energy ? process.cpuPowerWatts(elapsed:frame.elapsed) : process.cpu
            guard let value,value.isFinite,value>=0 else {return nil};return (process,value)
        }.sorted {$0.1>$1.1}.prefix(3)
        return VStack(alignment:.leading,spacing:9) {
            heading(energy ? "PROCESS CPU POWER" : "CPU PROCESSES",color:energy ? .pink : .mint)
            if values.isEmpty {
                Spacer(minLength:0)
                Text("Unavailable").font(.system(size:16,weight:.medium)).foregroundStyle(.secondary)
                Text(energy ? "Process energy not available" : "Waiting for CPU deltas").font(.system(size:9)).foregroundStyle(.tertiary)
                Spacer(minLength:0)
            } else {
                ForEach(Array(values),id:\.0.id) {process,value in
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:6) {
                            Text(process.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                            Text(energy ? String(format:"%.2f W",value) : String(format:"%.0f%%",value)).monospacedDigit().layoutPriority(1)
                        }.font(.system(size:10,weight:.medium))
                        GeometryReader {geometry in
                            Capsule().fill(.primary.opacity(0.06))
                            Capsule().fill((energy ? Color.pink : .mint).opacity(0.65)).frame(width:geometry.size.width*min(1,max(0,value/max(values.first?.1 ?? 1,0.001))))
                        }.frame(height:3)
                    }
                }
                Spacer(minLength:0)
            }
            Text(energy ? "Estimated CPU power" : "CPU · 100% = one core").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
        }.help(energy ? "Estimated CPU power from each process’s recorded CPU energy delta and the actual elapsed interval. This is not Apple’s Energy Impact score, GPU power, or whole-device power." : "Process CPU percentages use 100% for one logical CPU.")
    }
    private var applicationPowerTile:some View {
        let groups=AppPowerGrouping.snapshot(frame)
        let shown=Array(groups.prefix(3))
        let measured=groups.reduce(0) {$0+$1.measuredEnergyProcesses}
        let observed=groups.reduce(0) {$0+$1.observedProcesses}
        let ceiling=max(0.001,shown.compactMap {usableAppPower($0)}.max() ?? 0)
        return VStack(alignment:.leading,spacing:9) {
            heading("APPS CPU POWER",color:.pink)
            if shown.isEmpty {
                Spacer(minLength:0)
                Text("Unavailable").font(.system(size:16,weight:.medium)).foregroundStyle(.secondary)
                Spacer(minLength:0)
            } else {
                ForEach(shown) {group in
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:5) {
                            Text(group.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                            if group.isPartial || group.hasUnattributedProcesses {
                                Circle().fill(Color.orange.opacity(0.85)).frame(width:4,height:4).accessibilityLabel("Partial coverage")
                            }
                            Text(usableAppPower(group).map {String(format:"%.2f W",$0)} ?? "—").monospacedDigit().layoutPriority(1)
                        }.font(.system(size:10,weight:.medium))
                        GeometryReader {geometry in
                            Capsule().fill(.primary.opacity(0.06))
                            if let watts=usableAppPower(group) {Capsule().fill(Color.pink.opacity(0.65)).frame(width:geometry.size.width*min(1,watts/ceiling))}
                        }.frame(height:3)
                    }.help(applicationPowerHelp(group))
                }
                Spacer(minLength:0)
            }
            Text("Estimated · \(measured)/\(observed) measured").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
                .help("CPU energy available for \(measured) of \(observed) observed processes. \(frame.denied<0 ? "Process query coverage unavailable." : "\(frame.denied) process queries denied.") Totals include only measured, observed helpers; missing energy is not zero.")
        }.help("Estimated CPU power grouped by application and its observed helpers. Orange dots indicate partial energy coverage or denied process queries. Tools without an identified application remain separate. This is not Apple’s Energy Impact score, GPU power, or whole-device power.")
    }
    private var energyImpactTile:some View {
        let values=Array(popupEnergyImpactRows(frame).prefix(3))
        return VStack(alignment:.leading,spacing:9) {
            heading("ENERGY IMPACT",color:.orange)
            if values.isEmpty {
                Spacer(minLength:0)
                Text("Unavailable").font(.system(size:16,weight:.medium)).foregroundStyle(.secondary)
                Text(frame.energyImpact == nil ? "Waiting for an energy sample" : "No matching process sample").font(.system(size:9)).foregroundStyle(.tertiary)
                Spacer(minLength:0)
            } else {
                ForEach(values) {row in
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:6) {
                            Text(row.process.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                            Text(String(format:"%.1f",row.impact)).monospacedDigit().layoutPriority(1)
                        }.font(.system(size:10,weight:.medium))
                        GeometryReader {geometry in
                            Capsule().fill(.primary.opacity(0.06))
                            Capsule().fill(Color.orange.opacity(0.65)).frame(width:geometry.size.width*min(1,row.impact/max(values.first?.impact ?? 1,0.001)))
                        }.frame(height:3)
                    }
                }
                Spacer(minLength:0)
            }
            Text("Apple · unitless process score").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
        }.help("Apple’s relative process Energy Impact score, normalized per second by powermetrics. It is unitless, not CPU watts. Values match the recorded process PID and lifetime and expire after 15 seconds. This does not reproduce Activity Monitor’s exact application grouping. Enable the signed energy collector in Preferences for live samples.")
    }
    private func usableAppPower(_ group:AppPowerGroup)->Double? {
        guard let watts=group.cpuPowerWatts,watts.isFinite,watts>=0 else {return nil}
        return watts
    }
    private func applicationPowerHelp(_ group:AppPowerGroup)->String {
        let ownership=group.id.hasPrefix("app:") ? "Application with observed helpers." : "No identified application; this process is shown separately."
        let denied=group.hasUnattributedProcesses ? " Some process queries were denied, so additional helpers may be absent." : ""
        return "\(group.name): CPU energy measured for \(group.measuredEnergyProcesses)/\(group.observedProcesses) observed processes. \(ownership)\(denied) Missing energy is unavailable, not zero."
    }
    private func heading(_ title:String,color:Color)->some View {
        HStack(spacing:5) {Circle().fill(color).frame(width:4,height:4);Text(title).font(.system(size:8,weight:.semibold)).tracking(0.8).lineLimit(1)}.foregroundStyle(.secondary)
    }
}

struct PopupEnergyImpactRow:Identifiable {
    let process:ProcessRow
    let impact:Double
    var id:String {process.id}
}
func popupEnergyImpactRows(_ frame:Frame)->[PopupEnergyImpactRow] {
    guard frame.energyImpact != nil else {return []}
    return frame.processes.compactMap {process in
        guard let value=popupEnergyImpactValue(process,in:frame) else {return nil}
        return PopupEnergyImpactRow(process:process,impact:value)
    }.sorted {$0.impact == $1.impact ? $0.process.pid<$1.process.pid : $0.impact>$1.impact}
}
func popupLeadingEnergyImpact(_ frame:Frame)->PopupEnergyImpactRow? {
    guard frame.energyImpact != nil else {return nil}
    var leading:PopupEnergyImpactRow?
    for process in frame.processes {
        guard let value=popupEnergyImpactValue(process,in:frame) else {continue}
        if leading == nil || value>(leading?.impact ?? -1) || (value==leading?.impact && process.pid<(leading?.process.pid ?? .max)) {
            leading=PopupEnergyImpactRow(process:process,impact:value)
        }
    }
    return leading
}
private func popupEnergyImpactValue(_ process:ProcessRow,in frame:Frame)->Double? {
    guard let sample=frame.energyImpact,process.start>0,
          let task=sample.task(forPID:process.pid,processStart:Date(timeIntervalSince1970:Double(process.start)/1e6),at:frame.time,maximumAge:15),
          let value=task.energyImpactPerSecond,value.isFinite,value>=0 else {return nil}
    return value
}
struct PopupImpactPoint:Identifiable {
    let id:String
    let time:Date
    let value:Double
    let segment:String
}
func popupProcessImpactHistory(_ frames:[Frame],processID:String?)->[PopupImpactPoint] {
    guard let processID else {return []}
    var seen=Set<String>(),run=0,previousEnd:Date?
    return frames.sorted {$0.time<$1.time}.compactMap {frame in
        guard let capture=frame.energyImpact,!capture.id.isEmpty,
              let process=frame.processes.first(where:{$0.id==processID}),
              let value=popupEnergyImpactValue(process,in:frame) else {run+=1;return nil}
        guard seen.insert(capture.id).inserted else {return nil}
        if let previousEnd,capture.endedAt.timeIntervalSince(previousEnd)>max(2,(frame.cadence ?? frame.elapsed ?? 5)*1.5) {run+=1}
        previousEnd=capture.endedAt
        return PopupImpactPoint(id:capture.id,time:capture.endedAt,value:value,segment:"\(frame.segment ?? "legacy")-\(run)")
    }
}

private struct PopupImpactSpark:View {
    let frames:[Frame]
    let processID:String?
    var body:some View {
        let points=popupProcessImpactHistory(frames,processID:processID)
        Chart(points) {point in
            AreaMark(x:.value("Time",point.time),yStart:.value("Baseline",0),yEnd:.value("Score",point.value),series:.value("Segment",point.segment))
                .foregroundStyle(LinearGradient(colors:[Color.orange.opacity(0.22),Color.orange.opacity(0.025)],startPoint:.top,endPoint:.bottom))
            LineMark(x:.value("Time",point.time),y:.value("Score",point.value),series:.value("Segment",point.segment))
                .foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth:1.6,lineCap:.round,lineJoin:.round))
        }.chartYScale(domain:0...max(1,(points.map(\.value).max() ?? 1)*1.08)).chartXAxis(.hidden).chartYAxis(.hidden)
            .overlay(alignment:.bottom) {Rectangle().fill(.primary.opacity(0.08)).frame(height:0.5)}
            .accessibilityLabel("Selected leading process Energy Impact history, unitless; gaps indicate missing captures")
    }
}

func popupDiskRate(_ frame:Frame,read:Bool)->Double? {
    guard let elapsed=frame.elapsed,elapsed.isFinite,elapsed>0 else {return nil}
    let deltas=frame.processes.compactMap {read ? $0.read : $0.written}
    guard !deltas.isEmpty else {return nil}
    return deltas.reduce(0.0) {$0+Double($1)}/elapsed
}

func popupCPUPower(_ frame:Frame)->Double? {
    var total=0.0,measured=false
    for process in frame.processes {
        guard let watts=process.cpuPowerWatts(elapsed:frame.elapsed),watts.isFinite,watts>=0 else {continue}
        total+=watts;measured=true
    }
    return measured && total.isFinite ? total : nil
}

struct PopupRateValue:Equatable {
    let value:String
    let unit:String
    var description:String {unit.isEmpty ? "unavailable" : "\(value) \(unit)"}
}
func popupRateValue(_ rate:Double?)->PopupRateValue {
    guard let rate,rate.isFinite,rate>=0 else {return PopupRateValue(value:"—",unit:"")}
    let units=["B/s","KB/s","MB/s","GB/s","TB/s"]
    var value=rate,index=0
    while value>=999.95 && index<units.count-1 {value/=1000;index+=1}
    return PopupRateValue(value:index==0 ? String(format:"%.0f",value) : String(format:"%.1f",value),unit:units[index])
}

private struct PopupPairedSpark:View {
    let frames:[Frame]
    let firstColor:Color
    let secondColor:Color
    let ceiling:Double?
    let firstValue:(Frame)->Double?
    let secondValue:(Frame)->Double?
    private struct Point:Identifiable {
        let time:Date
        let value:Double
        let lane:Int
        let segment:String
        var id:String {"\(time.timeIntervalSinceReferenceDate):\(lane)"}
    }
    private var points:[Point] {
        var result:[Point]=[]
        for lane in 0...1 {
            var run=0
            for frame in frames {
                let value=lane==0 ? firstValue(frame) : secondValue(frame)
                guard let value,value.isFinite,value>=0 else {run+=1;continue}
                result.append(Point(time:frame.time,value:value,lane:lane,segment:"\(lane)-\(frame.segment ?? "legacy")-\(run)"))
            }
        }
        return result
    }
    var body:some View {
        let samples=self.points
        let high=max(1,ceiling ?? samples.map(\.value).max() ?? 1)
        Chart(samples) {point in
            if point.lane==0 {
                AreaMark(x:.value("Time",point.time),yStart:.value("Baseline",0),yEnd:.value("Value",point.value),series:.value("Segment",point.segment))
                    .foregroundStyle(LinearGradient(colors:[firstColor.opacity(0.19),firstColor.opacity(0.02)],startPoint:.top,endPoint:.bottom))
            }
            LineMark(x:.value("Time",point.time),y:.value("Value",point.value),series:.value("Segment",point.segment))
                .foregroundStyle(point.lane==0 ? firstColor : secondColor)
                .lineStyle(StrokeStyle(lineWidth:1.7,lineCap:.round,lineJoin:.round,dash:point.lane==0 ? [] : [3,2]))
        }.chartYScale(domain:0...high).chartXAxis(.hidden).chartYAxis(.hidden)
            .overlay(alignment:.bottom) {Rectangle().fill(.primary.opacity(0.08)).frame(height:0.5)}
            .accessibilityLabel("Paired recent rates on a shared scale; gaps indicate unavailable samples")
    }
}

private struct PopupSpark:View {
    let frames:[Frame]
    let color:Color
    let ceiling:Double?
    let value:(Frame)->Double?
    private struct Point:Identifiable {let id:Date;let value:Double;let segment:String}
    private var points:[Point] {
        var run=0
        return frames.compactMap {frame in
            guard let value=value(frame),value.isFinite else {run+=1;return nil}
            return Point(id:frame.time,value:value,segment:(frame.segment ?? "legacy")+"-\(run)"+((frame.power?.externalPower == true) ? "-ac" : "-battery"))
        }
    }
    private var range:ClosedRange<Double> {
        let values=points.map(\.value)
        let low=min(0,values.min() ?? 0)
        let high=ceiling ?? max(1,values.max() ?? 1)
        return low...max(low+1,high)
    }
    var body:some View {
        Chart(points) {point in
            AreaMark(x:.value("Time",point.id),yStart:.value("Baseline",0),yEnd:.value("Value",point.value),series:.value("Segment",point.segment))
                .foregroundStyle(LinearGradient(colors:[color.opacity(0.27),color.opacity(0.025)],startPoint:.top,endPoint:.bottom))
            LineMark(x:.value("Time",point.id),y:.value("Value",point.value),series:.value("Segment",point.segment))
                .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth:1.6,lineCap:.round,lineJoin:.round))
        }.chartYScale(domain:range).chartXAxis(.hidden).chartYAxis(.hidden)
            .overlay(alignment:.bottom) {Rectangle().fill(.primary.opacity(0.08)).frame(height:0.5)}
            .accessibilityLabel("Recent metric history; discontinuities indicate missing samples")
    }
}
