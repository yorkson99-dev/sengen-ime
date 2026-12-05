// SPDX-License-Identifier: MulanPSL-2.0
import AppKit
import SwiftUI

@MainActor struct SengenCorpusPilotSettings:View {
  private let pilot=SengenCorpusPilot.shared
  @State private var joined=false
  @State private var running=false
  @State private var options=SengenCorpusPilot.Options()
  @State private var rows=[SengenCorpusPilot.Row]()
  @State private var selection:UUID?
  @State private var reviewing=false
  @State private var message=""
  private func refresh() {
    joined=pilot.joined;running=pilot.running;options=pilot.options
    rows=pilot.rows()
    if let err=pilot.storageError {message=err}
    else if pilot.capacityReached {message="已達保存上限，請先檢視、匯出或清除紀錄。"}
  }
  private func confirm(_ title:String,_ detail:String,_ action:String)->Bool {
    let alert=NSAlert();alert.messageText=title;alert.informativeText=detail
    alert.addButton(withTitle:action);alert.addButton(withTitle:"取消")
    return alert.runModal() == .alertFirstButtonReturn
  }
  private func membership(_ value:Bool) {
    if value {
      guard confirm("加入語料分析改進計畫？",
        "自願提供川源送出的繁體中文字音詞頻及手動改選資料，協助改善選字。兩項同時開啟時另外保留不連結語句的單字改選觀測。資料留在本機，不自動上傳；詞頻也可能包含私人字詞。完整語句另行同意。遇到工作機密、帳密、金融或私人內容請先暫停。可以隨時退出、檢視、刪除及自主匯出。",
        "同意加入") else {return}
      pilot.join();pilot.setRunning(true)
    } else {
      let alert=NSAlert();alert.messageText="退出語料分析改進計畫？"
      alert.informativeText="立即停止收集，可選擇保留既有紀錄供日後匯出，或將本機研究資料清除。"
      alert.addButton(withTitle:"退出並保留");alert.addButton(withTitle:"退出並清除");alert.addButton(withTitle:"取消")
      let result=alert.runModal()
      if result == .alertFirstButtonReturn {pilot.leave(clear:false)}
      else if result == .alertSecondButtonReturn {pilot.leave(clear:true)}
    }
    refresh()
  }
  private func option(_ path:WritableKeyPath<SengenCorpusPilot.Options,Bool>,corpus:Bool=false)->Binding<Bool> {
    Binding(get:{options[keyPath:path]},set:{value in
      if corpus,value,!confirm("收集完整語句？","完整已送出語句可能包含姓名、聯絡方式、私人對話及他人的資訊。請只在適合分享的文字輸入時開啟，匯出前逐筆檢視。","同意收集") {return}
      var changed=options;changed[keyPath:path]=value;pilot.setOptions(changed);refresh()
    })
  }
  private func openReview() {
    // Freeze the preview: the eventual export must match what was reviewed.
    pilot.setRunning(false);refresh();selection=nil;reviewing=true
  }
  private func export() {
    guard !pilot.running,confirm("匯出已檢視的研究資料？","匯出檔可能包含私人資訊。請自行決定是否提供給開發者；匯出不代表同意直接用於訓練。","匯出") else {return}
    let panel=NSSavePanel();panel.nameFieldStringValue="川源-語料分析報告.json"
    guard panel.runModal() == .OK,let url=panel.url else {return}
    do {try pilot.reportData().write(to:url,options:.atomic);message="已匯出。請確認檔案內容後再自行分享。"}
    catch {message="匯出失敗。"}
  }
  var body:some View {
    VStack(alignment:.leading,spacing:12) {
      Toggle("加入語料分析改進計畫",isOn:Binding(get:{joined},set:membership))
      if joined {
        Toggle(running ? "收集狀態：收集中":"收集狀態：已暫停",isOn:Binding(get:{running},set:{pilot.setRunning($0);refresh()}))
        Text("單擊 ～ 鍵，在未組字時選擇第一項快速開始或暫停。每次重啟預設暫停。").font(.caption).foregroundStyle(.secondary)
        Divider()
        Toggle("日常輸入字音及詞頻",isOn:option(\.frequency))
        Toggle("人工改選紀錄",isOn:option(\.corrections))
        Text("兩項同時開啟才另外記錄不連結語句的單字改選觀測分母。未改選不代表正確。").font(.caption).foregroundStyle(.secondary)
        Toggle("完整輸入語料（含詞界）",isOn:option(\.corpus,corpus:true))
        Text("用於臺灣日常用語、上下文及新詞發掘；詞界為引擎判斷，非人工標準答案。").font(.caption).foregroundStyle(.secondary)
        Toggle("解碼統計（不含文字）",isOn:option(\.diagnostics))
      }
      Text("詞頻項目：\(rows.filter{$0.kind=="word"}.count)　改選：\(rows.filter{$0.kind=="correction"}.count)　語句：\(rows.filter{$0.kind=="corpus"}.count)")
        .font(.caption).foregroundStyle(.secondary)
      Text("本次啟動未保存批次：\(pilot.droppedSnapshotsThisLaunch)").font(.caption).foregroundStyle(.secondary)
      HStack {
        Button("重新整理"){refresh()}
        Spacer()
        Button("清除紀錄",role:.destructive) {
          if confirm("清除本機研究紀錄？","不影響選字記憶與使用者詞庫。","清除") {pilot.clear();refresh()}
        }
        Button("檢視及匯出報告…"){openReview()}
      }
      Text("所有研究資料只在本機保存，不會自動上傳。").font(.caption).foregroundStyle(.secondary)
      if !message.isEmpty {Text(message).font(.caption)}
    }
    .onAppear{refresh()}
    .onReceive(NotificationCenter.default.publisher(for:SengenCorpusPilot.changed)){_ in refresh()}
    .sheet(isPresented:$reviewing) {
      VStack(alignment:.leading,spacing:10) {
        Text("檢視語料分析紀錄").font(.title3.bold())
        Text("檢視時已暫停收集。同一字詞可能出現在詞頻、改選、單字觀測及語句中；請刪除所有不宜分享的相關項目。").font(.caption)
        Table(rows,selection:$selection) {
          TableColumn("類型"){row in Text(row.kind=="word" ? "詞頻":row.kind=="correction" ? "改選":row.kind=="diagnostic" ? "解碼統計":row.kind=="observation" ? "單字觀測":"語句")}
          TableColumn("內容"){row in Text(row.text)}
          TableColumn("原字"){row in Text(row.before ?? "—")}
          TableColumn("次數"){row in Text(String(row.count))}
        }
        if let row=rows.first(where:{$0.id==selection}) {
          ScrollView {Text(row.text+"\n"+row.readings.joined(separator:" ")+"\n"+(row.before.map{"改選前："+$0} ?? "")).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(height:90)
        }
        HStack {
          Button("刪除選取項目",role:.destructive){if let selection {pilot.remove(selection);self.selection=nil;refresh()}}.disabled(selection==nil)
          Spacer()
          Button("匯出報告…"){export()}.disabled(rows.isEmpty)
          Button("完成"){reviewing=false}
        }
        Text(message).font(.caption)
      }.padding(20).frame(width:720,height:480)
    }
  }
}
