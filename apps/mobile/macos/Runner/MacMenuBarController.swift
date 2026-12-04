import Cocoa

/// 菜单栏与自由桌宠右键菜单的状态快照
struct MacMenuBarState {
  let workbenchOpen: Bool
  let petVisible: Bool
  let roamingEnabled: Bool
  let petAlwaysOnTop: Bool
  let workbenchAlwaysOnTop: Bool
}

/// 菜单动作委托协议：将用户点击转回 AppDelegate / WindowController 协调执行
protocol MacMenuBarControllerDelegate: AnyObject {
  func menuBarToggleWorkbench()
  func menuBarTogglePetOverlay()
  func menuBarToggleRoaming()
  func menuBarTogglePetAlwaysOnTop()
  func menuBarToggleWorkbenchAlwaysOnTop()
  func menuBarSummonPetHome()
  func menuBarQuickFeed()
  func menuBarOpenInbox()
  func menuBarOpenConsole()
  func menuBarOpenSettings()
  func menuBarQuit()
  func menuBarHandlePetContextCommand(_ command: String)
  func menuBarSetContextMenuOpen(_ open: Bool)
}

/// 负责 macOS 顶部常驻状态栏菜单与独立自由桌宠原生右键菜单的构建与同步
final class MacMenuBarController: NSObject {
  private weak var delegate: MacMenuBarControllerDelegate?

  private var statusItem: NSStatusItem?
  private var toggleWorkbenchMenuItem: NSMenuItem?
  private var togglePetMenuItem: NSMenuItem?
  private var roamingMenuItem: NSMenuItem?
  private var petPinMenuItem: NSMenuItem?
  private var workbenchPinMenuItem: NSMenuItem?

  init(delegate: MacMenuBarControllerDelegate) {
    self.delegate = delegate
    super.init()
  }

  func setupStatusBarItem(initialState: MacMenuBarState) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = item.button {
      if #available(macOS 11.0, *),
         let img = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Pocket Pet") {
        img.isTemplate = true
        button.image = img
      } else {
        button.title = "釉"
      }
      button.toolTip = "Pocket Pet · 釉丸桌面伴侣"
    }

    let menu = NSMenu()

    let toggleWorkbenchItem = NSMenuItem(
      title: "显示 / 隐藏控制台工作台",
      action: #selector(handleMenuToggleWorkbench),
      keyEquivalent: "p"
    )
    toggleWorkbenchItem.target = self
    self.toggleWorkbenchMenuItem = toggleWorkbenchItem
    menu.addItem(toggleWorkbenchItem)

    let togglePetItem = NSMenuItem(
      title: "显示桌面自由桌宠",
      action: #selector(handleMenuTogglePetOverlay),
      keyEquivalent: "m"
    )
    togglePetItem.target = self
    self.togglePetMenuItem = togglePetItem
    menu.addItem(togglePetItem)

    let roamItem = NSMenuItem(
      title: "桌宠自主漫步",
      action: #selector(handleMenuToggleRoaming),
      keyEquivalent: ""
    )
    roamItem.target = self
    roamItem.state = initialState.roamingEnabled ? .on : .off
    self.roamingMenuItem = roamItem
    menu.addItem(roamItem)

    let petPinItem = NSMenuItem(
      title: "桌宠始终置顶",
      action: #selector(handleMenuTogglePetAlwaysOnTop),
      keyEquivalent: "t"
    )
    petPinItem.target = self
    petPinItem.state = initialState.petAlwaysOnTop ? .on : .off
    self.petPinMenuItem = petPinItem
    menu.addItem(petPinItem)

    let workbenchPinItem = NSMenuItem(
      title: "控制台窗口置顶",
      action: #selector(handleMenuToggleWorkbenchAlwaysOnTop),
      keyEquivalent: ""
    )
    workbenchPinItem.target = self
    workbenchPinItem.state = initialState.workbenchAlwaysOnTop ? .on : .off
    self.workbenchPinMenuItem = workbenchPinItem
    menu.addItem(workbenchPinItem)

    let summonItem = NSMenuItem(
      title: "唤回桌宠到当前屏幕右下角",
      action: #selector(handleMenuSummonPetHome),
      keyEquivalent: "0"
    )
    summonItem.target = self
    menu.addItem(summonItem)

    menu.addItem(NSMenuItem.separator())

    let quickFeedItem = NSMenuItem(
      title: "快速喂食釉丸",
      action: #selector(handleMenuQuickFeed),
      keyEquivalent: ""
    )
    quickFeedItem.target = self
    menu.addItem(quickFeedItem)

    let inboxItem = NSMenuItem(
      title: "打开决策信箱",
      action: #selector(handleMenuOpenInbox),
      keyEquivalent: "i"
    )
    inboxItem.target = self
    menu.addItem(inboxItem)

    let consoleItem = NSMenuItem(
      title: "打开连接器 Web 控制中心",
      action: #selector(handleMenuOpenConsole),
      keyEquivalent: "k"
    )
    consoleItem.target = self
    menu.addItem(consoleItem)

    let settingsItem = NSMenuItem(
      title: "桌面连接器与设置",
      action: #selector(handleMenuOpenSettings),
      keyEquivalent: ","
    )
    settingsItem.target = self
    menu.addItem(settingsItem)

    menu.addItem(NSMenuItem.separator())

    let quitItem = NSMenuItem(
      title: "退出 Pocket Pet",
      action: #selector(handleMenuQuit),
      keyEquivalent: "q"
    )
    quitItem.target = self
    menu.addItem(quitItem)

    item.menu = menu
    self.statusItem = item
    syncStates(initialState)
  }

  func syncStates(_ state: MacMenuBarState) {
    toggleWorkbenchMenuItem?.title = state.workbenchOpen ? "隐藏控制台工作台" : "打开控制台工作台"
    toggleWorkbenchMenuItem?.state = state.workbenchOpen ? .on : .off
    togglePetMenuItem?.title = state.petVisible ? "收起桌面自由桌宠" : "放出桌面自由桌宠"
    togglePetMenuItem?.state = state.petVisible ? .on : .off
    roamingMenuItem?.state = state.roamingEnabled ? .on : .off
    petPinMenuItem?.state = state.petAlwaysOnTop ? .on : .off
    workbenchPinMenuItem?.state = state.workbenchAlwaysOnTop ? .on : .off
  }

  func syncRoamingMenuState(_ roaming: Bool) {
    roamingMenuItem?.state = roaming ? .on : .off
  }

  /// 在独立自由桌宠窗口上弹出原生右键菜单（弹窗期间暂停 30Hz 透明穿透判定）
  func showPetContextMenu(
    args: [String: Any],
    in petWindow: NSWindow?,
    workbenchVisible: Bool,
    defaultRoaming: Bool,
    defaultFollowCursor: Bool,
    defaultAlwaysOnTop: Bool,
    defaultScale: Double
  ) -> Bool {
    guard let win = petWindow, let contentView = win.contentView else { return false }
    let summary = (args["summary"] as? String) ?? "釉丸 · 桌面伴侣"
    let foodCount = (args["foodCount"] as? NSNumber)?.intValue ?? 0
    let snackCount = (args["snackCount"] as? NSNumber)?.intValue ?? 0
    let medicineCount = (args["medicineCount"] as? NSNumber)?.intValue ?? 0
    let poopCount = (args["poopCount"] as? NSNumber)?.intValue ?? 0
    let coinDrop = (args["coinDrop"] as? NSNumber)?.intValue ?? 0
    let isSick = (args["isSick"] as? Bool) ?? false
    let isBusyActivity = (args["isBusyActivity"] as? Bool) ?? false
    let activityLabel = (args["activityLabel"] as? String) ?? ""
    let roamingEnabled = (args["roamingEnabled"] as? Bool) ?? defaultRoaming
    let roamingStyle = (args["roamingStyle"] as? String) ?? "free_screen"
    let followCursor = (args["followCursorEnabled"] as? Bool) ?? defaultFollowCursor
    let alwaysOnTop = (args["alwaysOnTop"] as? Bool) ?? defaultAlwaysOnTop
    let scale = (args["scale"] as? NSNumber)?.doubleValue ?? defaultScale
    let pendingCount = (args["pendingDecisionCount"] as? NSNumber)?.intValue ?? 0

    let menu = NSMenu(title: "Pocket Pet")
    menu.autoenablesItems = false

    let headerItem = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
    headerItem.isEnabled = false
    menu.addItem(headerItem)
    menu.addItem(NSMenuItem.separator())

    if coinDrop > 0 {
      menu.addItem(makeMenuItem("拾取掉落釉币 (+\(coinDrop))", command: "pet_collect_coins"))
    }
    menu.addItem(makeMenuItem("喂一顿正餐（余 \(foodCount)）", command: "pet_feed"))
    menu.addItem(makeMenuItem("递颗小零食（余 \(snackCount)）", command: "pet_snack"))
    let cleanTitle = poopCount > 0 ? "清理打理（待清理 ×\(poopCount)）" : "轻刷打理"
    menu.addItem(makeMenuItem(cleanTitle, command: "pet_clean"))
    let medTitle = isSick ? "轻声用药 · 恢复精神（余 \(medicineCount)）" : "轻声用药（余 \(medicineCount)）"
    menu.addItem(makeMenuItem(medTitle, command: "pet_medicine"))

    menu.addItem(NSMenuItem.separator())

    // 子菜单：互动表演（经典 QQ 宠物全套玩耍与随机动作）
    let tricksMenu = NSMenu(title: "互动表演")
    tricksMenu.addItem(makeMenuItem("随机表演一个", command: "pet_trick:random"))
    tricksMenu.addItem(NSMenuItem.separator())
    tricksMenu.addItem(makeMenuItem("摸摸头", command: "pet_trick:headpat"))
    tricksMenu.addItem(makeMenuItem("伸大懒腰", command: "pet_trick:stretch"))
    tricksMenu.addItem(makeMenuItem("打大哈欠", command: "pet_trick:yawn"))
    tricksMenu.addItem(makeMenuItem("打盹小憩", command: "pet_trick:doze"))
    tricksMenu.addItem(makeMenuItem("小喷嚏", command: "pet_trick:sneeze"))
    tricksMenu.addItem(makeMenuItem("哼着小曲", command: "pet_trick:hum"))
    tricksMenu.addItem(makeMenuItem("扑棱小飞", command: "pet_trick:flutter"))
    tricksMenu.addItem(makeMenuItem("东张西望", command: "pet_trick:look_around"))
    tricksMenu.addItem(makeMenuItem("原地踱步", command: "pet_trick:wander"))
    tricksMenu.addItem(makeMenuItem("歪头沉思", command: "pet_trick:ponder"))
    tricksMenu.addItem(makeMenuItem("暖心撒娇", command: "pet_trick:nuzzle"))
    tricksMenu.addItem(makeMenuItem("跳小舞步", command: "pet_trick:dance"))
    tricksMenu.addItem(makeMenuItem("俏皮打滚", command: "pet_trick:roll"))
    tricksMenu.addItem(makeMenuItem("蓬松抖羽", command: "pet_trick:fluff"))
    tricksMenu.addItem(makeMenuItem("旋风转圈", command: "pet_trick:twirl"))
    tricksMenu.addItem(makeMenuItem("礼貌鞠躬", command: "pet_trick:bow"))
    let tricksRoot = NSMenuItem(title: "互动表演", action: nil, keyEquivalent: "")
    tricksRoot.submenu = tricksMenu
    menu.addItem(tricksRoot)

    // 子菜单：外出日程（经典 QQ 宠物打工/学习/出游）
    let scheduleMenu = NSMenu(title: "外出日程")
    if isBusyActivity {
      let currentTitle = activityLabel.isEmpty ? "当前外出日程进行中" : "进行中：\(activityLabel)"
      let infoItem = NSMenuItem(title: currentTitle, action: nil, keyEquivalent: "")
      infoItem.isEnabled = false
      scheduleMenu.addItem(infoItem)
      scheduleMenu.addItem(NSMenuItem.separator())
      scheduleMenu.addItem(makeMenuItem("提前召回身边", command: "pet_activity_cancel"))
    } else {
      scheduleMenu.addItem(makeMenuItem("咖啡馆打工（2h · 赚釉币）", command: "pet_activity:work"))
      scheduleMenu.addItem(makeMenuItem("窗边安静学习（2h · 涨经验）", command: "pet_activity:study"))
      scheduleMenu.addItem(makeMenuItem("轻装小旅行（3h · 带明信片）", command: "pet_activity:travel"))
    }
    let scheduleRoot = NSMenuItem(title: "外出日程", action: nil, keyEquivalent: "")
    scheduleRoot.submenu = scheduleMenu
    menu.addItem(scheduleRoot)

    menu.addItem(NSMenuItem.separator())

    // 自由桌宠行为控制
    menu.addItem(
      makeMenuItem(
        "桌面自主漫步",
        command: roamingEnabled ? "pet_roam_off" : "pet_roam_on",
        checked: roamingEnabled
      )
    )
    let roamStyleMenu = NSMenu(title: "漫步方式")
    roamStyleMenu.addItem(
      makeMenuItem(
        "全屏自由巡游",
        command: "pet_roam_style:free_screen",
        checked: roamingStyle != "dock_stroll"
      )
    )
    roamStyleMenu.addItem(
      makeMenuItem(
        "贴底 Dock 漫步",
        command: "pet_roam_style:dock_stroll",
        checked: roamingStyle == "dock_stroll"
      )
    )
    let roamStyleRoot = NSMenuItem(title: "漫步方式", action: nil, keyEquivalent: "")
    roamStyleRoot.submenu = roamStyleMenu
    menu.addItem(roamStyleRoot)

    menu.addItem(
      makeMenuItem(
        "目光追随鼠标",
        command: followCursor ? "pet_follow_cursor_off" : "pet_follow_cursor_on",
        checked: followCursor
      )
    )
    menu.addItem(
      makeMenuItem(
        "始终置顶浮于应用之上",
        command: alwaysOnTop ? "pet_always_on_top_off" : "pet_always_on_top_on",
        checked: alwaysOnTop
      )
    )

    // 子菜单：桌宠体型缩放
    let scaleMenu = NSMenu(title: "宠物大小")
    scaleMenu.addItem(makeMenuItem("小巧（82%）", command: "pet_scale:0.82", checked: scale <= 0.90))
    scaleMenu.addItem(
      makeMenuItem("标准（100%）", command: "pet_scale:1.0", checked: scale > 0.90 && scale < 1.12)
    )
    scaleMenu.addItem(makeMenuItem("大只（122%）", command: "pet_scale:1.22", checked: scale >= 1.12))
    let scaleRoot = NSMenuItem(title: "宠物大小", action: nil, keyEquivalent: "")
    scaleRoot.submenu = scaleMenu
    menu.addItem(scaleRoot)

    // 子菜单：瞬移至屏幕任意位置
    let moveMenu = NSMenu(title: "瞬移到…")
    moveMenu.addItem(makeMenuItem("左上角", command: "pet_teleport:top_left"))
    moveMenu.addItem(makeMenuItem("右上角", command: "pet_teleport:top_right"))
    moveMenu.addItem(makeMenuItem("左下角", command: "pet_teleport:bottom_left"))
    moveMenu.addItem(makeMenuItem("右下角（默认）", command: "pet_teleport:bottom_right"))
    moveMenu.addItem(makeMenuItem("屏幕正中", command: "pet_teleport:center"))
    let moveRoot = NSMenuItem(title: "瞬移到…", action: nil, keyEquivalent: "")
    moveRoot.submenu = moveMenu
    menu.addItem(moveRoot)

    menu.addItem(NSMenuItem.separator())

    if pendingCount > 0 {
      menu.addItem(makeMenuItem("打开待拍板决策（\(pendingCount)）", command: "open_inbox"))
    }
    menu.addItem(makeMenuItem("语音对话", command: "open_voice"))
    menu.addItem(makeMenuItem("成长档案与换装", command: "open_archive"))
    menu.addItem(
      makeMenuItem(
        workbenchVisible ? "切到控制台工作台" : "打开控制台工作台",
        command: "open_workbench"
      )
    )
    if workbenchVisible {
      menu.addItem(makeMenuItem("隐藏控制台工作台", command: "hide_workbench"))
    }
    menu.addItem(makeMenuItem("收起桌面自由桌宠", command: "hide_pet"))
    menu.addItem(NSMenuItem.separator())
    menu.addItem(makeMenuItem("退出 Pocket Pet", command: "quit_app"))

    delegate?.menuBarSetContextMenuOpen(true)
    let screenPt = NSEvent.mouseLocation
    let winPt = win.convertPoint(fromScreen: screenPt)
    let viewPt = contentView.convert(winPt, from: nil)
    menu.popUp(positioning: nil, at: viewPt, in: contentView)
    delegate?.menuBarSetContextMenuOpen(false)
    return true
  }

  private func makeMenuItem(
    _ title: String,
    command: String,
    checked: Bool = false
  ) -> NSMenuItem {
    let item = NSMenuItem(
      title: title,
      action: #selector(handleContextMenuCommand(_:)),
      keyEquivalent: ""
    )
    item.target = self
    item.representedObject = command
    item.state = checked ? .on : .off
    return item
  }

  @objc private func handleMenuToggleWorkbench() {
    delegate?.menuBarToggleWorkbench()
  }

  @objc private func handleMenuTogglePetOverlay() {
    delegate?.menuBarTogglePetOverlay()
  }

  @objc private func handleMenuToggleRoaming() {
    delegate?.menuBarToggleRoaming()
  }

  @objc private func handleMenuTogglePetAlwaysOnTop() {
    delegate?.menuBarTogglePetAlwaysOnTop()
  }

  @objc private func handleMenuToggleWorkbenchAlwaysOnTop() {
    delegate?.menuBarToggleWorkbenchAlwaysOnTop()
  }

  @objc private func handleMenuSummonPetHome() {
    delegate?.menuBarSummonPetHome()
  }

  @objc private func handleMenuQuickFeed() {
    delegate?.menuBarQuickFeed()
  }

  @objc private func handleMenuOpenInbox() {
    delegate?.menuBarOpenInbox()
  }

  @objc private func handleMenuOpenConsole() {
    delegate?.menuBarOpenConsole()
  }

  @objc private func handleMenuOpenSettings() {
    delegate?.menuBarOpenSettings()
  }

  @objc private func handleMenuQuit() {
    delegate?.menuBarQuit()
  }

  @objc private func handleContextMenuCommand(_ sender: NSMenuItem) {
    guard let command = sender.representedObject as? String else { return }
    delegate?.menuBarHandlePetContextCommand(command)
  }
}
