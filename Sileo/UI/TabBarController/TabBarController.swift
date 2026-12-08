//
//  TabBarController.swift
//  Sileo
//
//  Created by CoolStar on 4/20/20.
//  Copyright © 2022 Sileo Team. All rights reserved.
//

import Foundation
import LNPopupController
import ObjectiveC

/// Key for the frame the queue bar's title had after we moved it.
private var popupTitleShiftKey: UInt8 = 0

class TabBarController: UITabBarController, UITabBarControllerDelegate, LNPopupPresentationDelegate, UIAdaptivePresentationControllerDelegate, UIGestureRecognizerDelegate {
    static var singleton: TabBarController?
    private var downloadsController: UINavigationController?
    private var usesFixedQueue: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private let fixedQueue = UIButton(type: .custom)
    private let fixedQueueRing = UIImageView()
    private let fixedQueueTitle = UILabel()
    private let fixedQueueDetail = UILabel()
    private let fixedQueueNodes = UIStackView()
    private var fixedNodeViews: [UIStackView] = []
    private var fixedQueueNodeLines: [UIView] = []
    private var fixedQueueNodeSignature = ""
    private var fixedTaskClosing = false

    private func layoutFixedQueue() {
        guard usesFixedQueue else { return }
        if fixedQueue.superview == nil {
            fixedQueue.backgroundColor = .secondarySystemBackground
            fixedQueue.layer.cornerRadius = 38
            fixedQueue.layer.cornerCurve = .continuous
            fixedQueueTitle.font = .systemFont(ofSize: 13, weight: .semibold)
            fixedQueueTitle.lineBreakMode = .byTruncatingTail
            fixedQueueDetail.font = .systemFont(ofSize: 11)
            fixedQueueDetail.textColor = .secondaryLabel
            fixedQueueDetail.lineBreakMode = .byTruncatingTail
            fixedQueueNodes.axis = .horizontal
            fixedQueueNodes.alignment = .center
            fixedQueueNodes.distribution = .fillEqually
            fixedQueueNodes.spacing = 0
            fixedQueueNodes.isUserInteractionEnabled = false
            fixedQueueNodes.semanticContentAttribute = .unspecified
            fixedQueue.isAccessibilityElement = true
            for child in [fixedQueueRing, fixedQueueTitle, fixedQueueDetail] as [UIView] {
                child.isUserInteractionEnabled = false
                fixedQueue.addSubview(child)
            }
            fixedQueue.addSubview(fixedQueueNodes)
            fixedQueue.addTarget(self, action: #selector(openFixedTask), for: .touchUpInside)
            view.addSubview(fixedQueue)
        }
        let bottom: CGFloat
        if isFloatingEnabled, let capsule = floatingBackground, capsule.bounds.height > 0 {
            bottom = capsule.convert(capsule.bounds, to: view).minY - 10
        } else {
            bottom = tabBar.frame.minY - 10
        }
        UIView.performWithoutAnimation {
            let height: CGFloat = 76
            fixedQueue.frame = CGRect(x: 10, y: bottom - height, width: view.bounds.width - 20, height: height)
            fixedQueueRing.frame = CGRect(x: 14, y: (height - 40) / 2, width: 40, height: 40)
            let contentX: CGFloat = 66
            let contentWidth = max(0, fixedQueue.bounds.width - contentX - 18)
            fixedQueueNodes.frame = CGRect(x: contentX, y: 9, width: contentWidth, height: 34)
            fixedQueueTitle.frame = CGRect(x: contentX, y: 24, width: contentWidth, height: 22)
            fixedQueueDetail.frame = CGRect(x: contentX, y: 48, width: contentWidth, height: 18)
            let compact = contentWidth < 250 || UIFont.preferredFont(forTextStyle: .caption1).pointSize > 15
            fixedQueueNodes.isHidden = false
            fixedQueueTitle.isHidden = !compact
            fixedQueueNodes.frame.size.height = compact ? 14 : 34
            for column in fixedNodeViews { column.arrangedSubviews.last?.isHidden = compact }
            fixedQueue.isHidden = !popupIsPresented || TabBarController.popupIsOpen || fixedTaskClosing
        }
        if taskPeek == nil { view.bringSubviewToFront(fixedQueue) }
    }

    @objc private func openFixedTask() { presentPopupController() }

    private func finishFixedTaskClose() {
        fixedTaskClosing = false
        TabBarController.popupIsOpen = false
        applyFloatingStyle()
        layoutFixedQueue()
    }
    private(set) public var popupIsPresented = false
    private var popupLock = DispatchSemaphore(value: 1)
    private var shouldSelectIndex = -1
    private static let lastSelectedTabKey = "LastSelectedTab"
    private var fuckedUpSources = false
//    private let ipadModeMinWidth = CGFloat(752) //debug
    private let ipadModeMinWidth = CGFloat(768)
    
    private var popupQueueLock = DispatchSemaphore(value: 1)
    private static let popupQueueContext = 50
    private static let popupQueueKey = DispatchSpecificKey<Int>()
    private static let popupQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "Sileo.PopupQueue", qos: .userInitiated)
        queue.setSpecific(key: popupQueueKey, value: popupQueueContext)
        return queue
    }()
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        delegate = self
        TabBarController.singleton = self
        popupPresentationDelegate = self
        SileoScrollWatcher.shared.onChange = { [weak self] moving in
            self?.setFloatingBarFaded(moving)
        }
        SileoScrollWatcher.shared.install()
        view.addGestureRecognizer(scrollFadePan)
        
        let savedTab = UserDefaults.standard.integer(forKey: TabBarController.lastSelectedTabKey)
        if let count = viewControllers?.count, savedTab > 0, savedTab < count {
            selectedIndex = savedTab
        }
        
        downloadsController = UINavigationController(rootViewController: DownloadManager.shared.viewController)
        downloadsController?.isNavigationBarHidden = true
        downloadsController?.popupItem.title = ""
        downloadsController?.popupItem.subtitle = ""
        
        weak var weakSelf = self
        NotificationCenter.default.addObserver(weakSelf as Any,
                                               selector: #selector(updateSileoColors),
                                               name: SileoThemeManager.sileoChangedThemeNotification,
                                               object: nil)
        updateSileoColors()
        (self.tabBar as? TabBar)?.onLayout = { [weak self] in
            self?.applyFloatingStyle()
            self?.layoutFixedQueue()
        }
        // Install the saved item metrics before the first layout so the bar never has to resize on launch
        applyFloatingStyle()
        TabBarController.installPopupBarLayoutHook()
        popupBar.popupOpenGestureRecognizer.addTarget(self, action: #selector(popupBarTapped))
        installTaskPeekGesture()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(floatingTabBarChanged),
                                               name: Notification.Name("FloatingTabBar"),
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(liquidGlassChanged),
                                               name: Notification.Name("LiquidGlassTabBar"),
                                               object: nil)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.tabBar.layoutIfNeeded()
        applyFloatingStyle()
        
        self.updatePopup()
    }
    
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        shouldSelectIndex = tabBarController.selectedIndex
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        // Run after the tab bar relayout, otherwise the system may rebuild the icon view and drop the animation
        DispatchQueue.main.async { [weak self] in self?.animateSelectedIcon() }
        saveSelectedTab()
        if shouldSelectIndex == tabBarController.selectedIndex {
            if let splitViewController = viewController as? UISplitViewController {
                if let navController = splitViewController.viewControllers[0] as? UINavigationController {
                    navController.popToRootViewController(animated: true)
                }
            }
        }
        if tabBarController.selectedIndex == 4 && shouldSelectIndex == 4 {
            if let navController = tabBarController.viewControllers?[4] as? SileoNavigationController,
               let packageList = navController.viewControllers[0] as? PackageListViewController {
                packageList.searchController.searchBar.becomeFirstResponder()
            }
        }
        if tabBarController.selectedIndex == 3 && shouldSelectIndex == 3 {
            if let navController = tabBarController.viewControllers?[3] as? SileoNavigationController,
               let packageList = navController.viewControllers[0] as? PackageListViewController,
               let collectionView = packageList.collectionView {
                let yVal = -1 * collectionView.adjustedContentInset.top
                collectionView.setContentOffset(CGPoint(x: 0, y: yVal), animated: true)
            }
        }
        if tabBarController.selectedIndex ==  2 && !fuckedUpSources {
            if let sourcesSVC = tabBarController.viewControllers?[2] as? UISplitViewController,
               let sourcesNaVC = sourcesSVC.viewControllers[0] as? SileoNavigationController {
                if sourcesNaVC.presentedViewController == nil {
                    sourcesNaVC.popToRootViewController(animated: false)
                }
            }
            fuckedUpSources = true
        }
        if viewController as? SileoNavigationController != nil { return }
        if viewController as? SourcesSplitViewController != nil { return }
        fatalError("View Controller mismatch")
    }
    
    // Selection can also change in code (URLs, shortcuts), so this is also called when the app goes to the background
    func saveSelectedTab() {
        UserDefaults.standard.set(selectedIndex, forKey: TabBarController.lastSelectedTabKey)
    }

    func presentPopup() {
        presentPopup(completion: nil)
    }
    
    func presentPopup(animated:Bool = true, completion: (() -> Void)?) {
        NSLog("SileoLog: TabBarController.presentPopup \(popupIsPresented), \(downloadsController), \(completion)")

        guard let downloadsController = downloadsController, !popupIsPresented else {
            if let completion = completion {
                completion()
            }
            return
        }
        
        if usesFixedQueue {
            popupIsPresented = true
            layoutFixedQueue()
            updateQueueSummary()
            completion?()
            layoutFixedQueue()
            return
        }
        popupLock.wait()
        defer {
            popupLock.signal()
        }
        
        popupIsPresented = true
        popupContentView.isHidden = false
        configurePopupBarForPresentation()

        TabBarController.popupQueue.async {
            self.popupQueueLock.wait()
            DispatchQueue.main.async {
                self.presentPopupBar(withContentViewController: downloadsController, animated: animated) {
                    self.popupBar.alpha = 1
                    self.popupBar.isHidden = false
                    self.popupBarHiddenAt = nil
                    TabBarController.popupIsOpen = false
                    self.applyFloatingStyle()
                    completion?()
                    self.popupQueueLock.signal()
                }
            }
        }
        
        self.updateSileoColors()
    }
    
    func dismissPopup() {
        dismissPopup(completion: nil)
    }
    
    func dismissPopup(animated:Bool = true, completion: (() -> Void)?) {
        NSLog("SileoLog: TabBarController.dismissPopup \(popupIsPresented) \(completion)")

        guard popupIsPresented else {
            if let completion = completion {
                completion()
            }
            return
        }
        
        if usesFixedQueue {
            popupIsPresented = false
            dismissTaskPeek()
            fixedQueue.isHidden = true
            if fixedTaskClosing {
                completion?()
                return
            }
            if downloadsController?.presentingViewController != nil {
                fixedTaskClosing = true
                downloadsController?.dismiss(animated: animated) {
                    self.finishFixedTaskClose()
                    completion?()
                }
            } else {
                finishFixedTaskClose()
                completion?()
            }
            return
        }
        popupLock.wait()
        defer {
            popupLock.signal()
        }
        
        popupIsPresented = false
        dismissTaskPeek()
            
        TabBarController.popupQueue.async {
            self.popupQueueLock.wait()
            DispatchQueue.main.async {
                self.dismissPopupBar(animated: animated) {
                    self.popupBar.alpha = 1
                    self.popupBar.isHidden = false
                    self.popupBarHiddenAt = nil
                    TabBarController.popupIsOpen = false
                    self.applyFloatingStyle()
                    completion?()
                    self.popupQueueLock.signal()
                }
            }
        }
    }
    
    func presentPopupController() {
        self.presentPopupController(completion: nil)
    }
    
    func presentPopupController(completion: (() -> Void)?) {
        guard DownloadManager.shared.restoreBatch?.ownsTaskPresentation != true else { completion?(); return }
        NSLog("SileoLog: TabBarController.presentPopupController \(completion)")

        guard popupIsPresented else {
            if let completion = completion {
                completion()
            }
            return
        }
        
        if usesFixedQueue {
            guard let controller = downloadsController, presentedViewController == nil,
                  !fixedTaskClosing else { completion?(); return }
            dismissTaskPeek()
            TabBarController.popupIsOpen = true
            fixedQueue.isHidden = true
            controller.modalPresentationStyle = .pageSheet
            if let sheet = controller.sheetPresentationController {
                sheet.detents = [.large()]
                sheet.prefersGrabberVisible = false
            }
            controller.presentationController?.delegate = self
            present(controller, animated: true, completion: completion)
            return
        }
        popupLock.wait()
        defer {
            popupLock.signal()
        }
        
        dismissTaskPeek()
        self.openPopup(animated: true, completion: completion)
    }
    
    /// Everything the bar is told before it is presented. The same call runs
    /// when it is presented again after the window closes, so the bar comes
    /// back with the height and the style it had when install first showed it.
    private func configurePopupBarForPresentation() {
        self.popupContentView.popupCloseButtonAutomaticallyUnobstructsTopBars = false
        self.popupContentView.popupCloseButtonStyle = .none
        self.popupBar.toolbar.tag = WHITE_BLUR_TAG
        self.popupBar.barStyle = .prominent
        self.updateSileoColors()
        self.popupBar.toolbar.setBackgroundImage(nil, forToolbarPosition: .any, barMetrics: .default)
        self.popupBar.tabBarHeight = floatingPopupTabBarHeight
        if UIDevice.current.userInterfaceIdiom == .pad {
            self.popupBar.isInlineWithTabBar = true
            self.popupBar.tabBarHeight += 1
        }
        self.popupBar.progressViewStyle = .bottom
        self.popupInteractionStyle = .drag
    }

    func dismissPopupController() {
        self.dismissPopupController(completion: nil)
    }
    
    func dismissPopupController(completion: (() -> Void)?) {
        NSLog("SileoLog: TabBarController.dismissPopupController \(completion)")

        guard popupIsPresented else {
            completion?()
            return
        }
        
        if usesFixedQueue {
            guard !fixedTaskClosing else { return }
            guard downloadsController?.presentingViewController != nil else {
                finishFixedTaskClose()
                completion?()
                return
            }
            fixedTaskClosing = true
            downloadsController?.dismiss(animated: true) {
                self.finishFixedTaskClose()
                completion?()
            }
            return
        }
        popupLock.wait()
        defer {
            popupLock.signal()
        }
        
        // The bar stays in place and only transparent while the window closes;
        // it is what the window lands on.
        popupIsClosing = true
        cancelPopupBarReveal()
        TabBarController.popupIsOpen = false
        popupBar.isHidden = false
        popupBar.alpha = 0
        popupBarHiddenAt = nil
        tabBar.isHidden = false
        applyFloatingStyle()

        self.closePopup(animated: false, completion: {
            TabBarController.popupIsOpen = false
            self.popupBarHiddenAt = nil
            self.revealPopupBarAfterClose()
            completion?()
        })
    }
    
    func updatePopup() {
        updatePopup(completion: nil)
    }
    
    private func queueNodeImage(_ nodes: [DownloadsTableViewController.TaskPresentation.Node], failed: Bool) -> UIImage {
        let size = CGSize(width: 40, height: 40)
        return UIGraphicsImageRenderer(size: size).image { context in
            guard !nodes.isEmpty else { return }
            let cg = context.cgContext
            let pitch = size.width / CGFloat(nodes.count)
            cg.setLineWidth(1.2)
            if nodes.count > 1 {
                for index in 0..<(nodes.count - 1) {
                    let left = CGPoint(x: pitch * (CGFloat(index) + 0.5) + 4, y: 15)
                    let right = CGPoint(x: pitch * (CGFloat(index) + 1.5) - 4, y: 15)
                    cg.setStrokeColor((nodes[index].state == "complete" ? (view.tintColor ?? .systemTeal) : .tertiaryLabel).cgColor)
                    cg.move(to: left); cg.addLine(to: right); cg.strokePath()
                }
            }
            for (index, node) in nodes.enumerated() {
                let center = CGPoint(x: pitch * (CGFloat(index) + 0.5), y: 15)
                let rect = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
                let color: UIColor = node.state == "failed" ? .systemRed
                    : node.state == "complete" || node.state == "running" ? (view.tintColor ?? .systemTeal) : .tertiaryLabel
                cg.setFillColor(node.state == "complete" ? color.cgColor : UIColor.clear.cgColor)
                cg.setStrokeColor(color.cgColor)
                cg.fillEllipse(in: rect); cg.strokeEllipse(in: rect)
            }
            let caption = nodes.first(where: { $0.state == "running" || $0.state == "failed" || $0.state == "cancelled" })?.title
                ?? nodes.last?.title ?? ""
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 7, weight: .medium), .foregroundColor: failed ? UIColor.systemRed : UIColor.label]
            let text = NSAttributedString(string: caption, attributes: attributes)
            let textSize = text.size()
            text.draw(in: CGRect(x: max(0, (size.width - textSize.width) / 2), y: 25, width: min(size.width, textSize.width), height: 10))
        }
    }

    private func updateFixedQueueNodes(_ items: [DownloadsTableViewController.TaskPresentation.Node]) {
        let signature = items.map { "\($0.title):\($0.state)" }.joined(separator: "|")
            + ":\(UIAccessibility.isReduceMotionEnabled):\(traitCollection.userInterfaceStyle.rawValue)"
            + ":\(fixedQueueNodes.effectiveUserInterfaceLayoutDirection.rawValue):\(String(describing: view.tintColor))"
        guard signature != fixedQueueNodeSignature else { return }
        fixedQueueNodeSignature = signature
        fixedQueueNodes.arrangedSubviews.forEach { fixedQueueNodes.removeArrangedSubview($0); $0.removeFromSuperview() }
        fixedQueueNodeLines.forEach { $0.removeFromSuperview() }
        fixedQueueNodeLines = items.dropLast().map { _ in
            let line = UIView()
            line.isUserInteractionEnabled = false
            line.translatesAutoresizingMaskIntoConstraints = false
            fixedQueueNodes.insertSubview(line, at: 0)
            return line
        }
        fixedNodeViews = items.map { item in
            let column = UIStackView()
            column.isUserInteractionEnabled = false
            column.axis = .vertical
            column.alignment = .center
            column.distribution = .fill
            column.spacing = 0
            let marker = UILabel()
            marker.font = .systemFont(ofSize: 12, weight: .semibold)
            marker.textAlignment = .center
            let color: UIColor = item.state == "failed" ? .systemRed
                : item.state == "complete" ? .systemGreen
                : item.state == "running" ? .systemTeal
                : item.state == "cancelled" ? .secondaryLabel : UIColor.systemTeal.withAlphaComponent(0.55)
            marker.textColor = color
            marker.text = item.state == "complete" ? "✓" : item.state == "failed" ? "!"
                : item.state == "cancelled" ? "×" : item.state == "running" ? "◌" : "○"
            let label = UILabel()
            label.font = .systemFont(ofSize: 9, weight: .medium)
            label.textAlignment = .center
            label.textColor = color
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.75
            label.text = item.title
            column.addArrangedSubview(marker)
            column.addArrangedSubview(label)
            column.accessibilityElements = [marker, label]
            if item.state == "running" && !UIAccessibility.isReduceMotionEnabled {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = CGFloat.pi * 2
                spin.duration = 1.2
                spin.repeatCount = .infinity
                marker.layer.add(spin, forKey: "task.rotation")
            }
            return column
        }
        fixedNodeViews.forEach { fixedQueueNodes.addArrangedSubview($0) }
        let rtl = fixedQueueNodes.effectiveUserInterfaceLayoutDirection == .rightToLeft
        for index in fixedQueueNodeLines.indices {
            let line = fixedQueueNodeLines[index]
            let first = fixedNodeViews[index].arrangedSubviews[0]
            let second = fixedNodeViews[index + 1].arrangedSubviews[0]
            NSLayoutConstraint.activate([
                line.heightAnchor.constraint(equalToConstant: 2),
                line.centerYAnchor.constraint(equalTo: first.centerYAnchor),
                line.leftAnchor.constraint(equalTo: (rtl ? second : first).centerXAnchor, constant: 9),
                line.rightAnchor.constraint(equalTo: (rtl ? first : second).centerXAnchor, constant: -9)
            ])
            let state = items[index].state
            line.backgroundColor = state == "complete" ? .systemGreen
                : state == "running" ? .systemTeal : UIColor.systemTeal.withAlphaComponent(0.25)
            if state == "running" && !UIAccessibility.isReduceMotionEnabled {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.25
                pulse.toValue = 1
                pulse.duration = 0.8
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                line.layer.add(pulse, forKey: "task.line.pulse")
            }
        }
    }

    /// Queue, peek and full window share one main-thread snapshot. No delayed
    /// download summary can overwrite the final result after apt has exited.
    private func updateQueueSummary() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updateQueueSummary() }
            return
        }
        let task = DownloadManager.shared.viewController.taskPresentation
        let finished = task.stage == 2 && !task.failed
        let progress = task.progress.flatMap { $0.isFinite ? CGFloat(max(0, min(1, $0))) : nil }
        let symbol = task.failed ? "exclamationmark" : finished ? "checkmark"
            : task.stage == 1 ? "shippingbox" : progress == nil ? "clock" : "arrow.down"
        let image = queueRingImage(fraction: finished ? 1 : progress, symbol: symbol, failed: task.failed)
        let nodeSummary = task.nodes.map { node in
            let marker = node.state == "complete" ? "✓" : node.state == "failed" ? "!"
                : node.state == "cancelled" ? "×" : node.state == "running" ? "◌" : "○"
            return marker + " " + node.title
        }.joined(separator: "   ›   ")
        let queueImage = image
        let percentage = task.progress.flatMap { value -> String? in
            guard value.isFinite, value < 1, !task.failed else { return nil }
            return "\(Int(max(0, min(1, value)) * 100))%"
        }
        let queueDetail = [task.title, percentage, task.detail.isEmpty ? nil : task.detail]
            .compactMap { $0 }.joined(separator: " · ")
        if let item = downloadsController?.popupItem {
            item.title = task.nodes.isEmpty ? task.title : nodeSummary
            item.subtitle = queueDetail
            item.image = queueImage
            item.progress = 0
        }
        if usesFixedQueue {
            fixedQueueRing.image = image
            fixedQueueTitle.text = task.title
            fixedQueueDetail.text = queueDetail
            fixedQueue.accessibilityLabel = [task.title, task.detail,
                task.nodes.map { "\($0.title), \(String(localizationKey: "Task_Node_State_\($0.state)"))" }.joined(separator: ", ")]
                .filter { !$0.isEmpty }.joined(separator: ", ")
            updateFixedQueueNodes(task.nodes)
            layoutFixedQueue()
        }
        taskPeek?.update(title: task.title, detail: task.detail,
                         rows: Array(task.rows.prefix(3)), image: image,
                         failed: task.failed, active: progress == nil && !task.failed && !finished
                            && (task.stage == 1 || DownloadManager.shared.queueRunning))
    }

    private var taskPeek: SileoTaskPeekView?
    private var taskPeekTimer: Timer?
    private lazy var taskPeekGesture = UILongPressGestureRecognizer(target: self, action: #selector(taskPeekPressed(_:)))

    private func installTaskPeekGesture() {
        taskPeekGesture.minimumPressDuration = 0.45
        taskPeekGesture.allowableMovement = 10
        if usesFixedQueue {
            layoutFixedQueue()
            fixedQueue.addGestureRecognizer(taskPeekGesture)
            return
        }
        popupBar.addGestureRecognizer(taskPeekGesture)
        // A short tap fails the long press immediately on release. A successful
        // hold consumes that touch, so releasing it cannot also open the window.
        popupBar.popupOpenGestureRecognizer.require(toFail: taskPeekGesture)
        // The framework moves this pan recognizer between the bar and content.
        // Never make full-window dismissal wait on a recognizer on the hidden bar.
        // Its own delegate arbitrates dragging against the bar-only long press.
    }

    @objc private func taskPeekPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, popupIsPresented,
              !TabBarController.popupIsOpen, taskPeek == nil,
              presentedViewController == nil else { return }
        let peek = SileoTaskPeekView()
        peek.onDismiss = { [weak self] in self?.dismissTaskPeek() }
        peek.onOpen = { [weak self] in
            self?.dismissTaskPeek()
            self?.presentPopupController()
        }
        view.addSubview(peek)
        taskPeek = peek
        updateQueueSummary()
        layoutTaskPeek()
        peek.alpha = 0
        peek.card.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 0.97, y: 0.97)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.15 : 0.3) {
            peek.alpha = 1
            peek.card.transform = .identity
        }
        UIAccessibility.post(notification: .screenChanged, argument: peek.heading)
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self = self, self.taskPeek != nil, self.view.window != nil,
                  self.popupIsPresented, !TabBarController.popupIsOpen,
                  UIApplication.shared.applicationState == .active else {
                timer.invalidate()
                self?.dismissTaskPeek()
                return
            }
            self.updateQueueSummary()
            self.layoutTaskPeek()
        }
        taskPeekTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func layoutTaskPeek() {
        guard let peek = taskPeek else { return }
        peek.frame = view.bounds
        let queueFrame = usesFixedQueue ? fixedQueue.frame : popupBar.convert(popupBar.bounds, to: view)
        peek.layoutCard(bottom: queueFrame.maxY, safeArea: view.safeAreaInsets)
        view.bringSubviewToFront(peek)
    }

    private func dismissTaskPeek() {
        taskPeekTimer?.invalidate()
        taskPeekTimer = nil
        guard let peek = taskPeek else { return }
        taskPeek = nil
        peek.removeFromSuperview()
    }

    private func queueRingImage(fraction: CGFloat?, symbol: String, failed: Bool) -> UIImage {
        let accent = failed ? UIColor.systemRed : view.tintColor ?? UIColor.systemTeal
        let track = UIColor.isDarkModeEnabled ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.12)
        return UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in
            let center = CGPoint(x: 20, y: 20)
            let circle = UIBezierPath(arcCenter: center, radius: 16, startAngle: -.pi / 2,
                                      endAngle: .pi * 1.5, clockwise: true)
            track.setStroke()
            circle.lineWidth = 2
            circle.stroke()
            if let fraction = fraction, fraction > 0 {
                let arc = UIBezierPath(arcCenter: center, radius: 16, startAngle: -.pi / 2,
                                       endAngle: -.pi / 2 + .pi * 2 * fraction, clockwise: true)
                accent.setStroke()
                arc.lineWidth = 2
                arc.lineCapStyle = .round
                arc.stroke()
            }
            let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(accent, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: 12, y: 12, width: 16, height: 16))
        }.withRenderingMode(.alwaysOriginal)
    }

    func updatePopup(animated:Bool = true, completion: (() -> Void)? = nil, bypass: Bool = false) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.updatePopup(animated: animated, completion: completion, bypass: bypass)
            }
            return
        }
        updateQueueSummary()
        func hideRegardless() {
            if UIDevice.current.userInterfaceIdiom == .pad && self.view.frame.width >= ipadModeMinWidth {
                downloadsController?.popupItem.title = String(localizationKey: "Queued_Package_Status")
                downloadsController?.popupItem.subtitle = String(format: String(localizationKey: "Package_Queue_Count"), 0)
                self.dismissPopupController()
                self.presentPopup(animated: animated, completion: completion)
            } else {
                self.dismissPopup(animated: animated, completion: completion)
            }
        }
//we should never dismiss the popup if the queue is not empty (will cause TabBar to never display anymore)
//        if bypass {
//            hideRegardless()
//            return
//        }
        
        let manager = DownloadManager.shared
        NSLog("SileoLog: updatePopup(\(completion),\(bypass)) : \(self.view.frame.width) : queueRunning=\(manager.queueRunning) aptRunning=\(manager.aptRunning)  aptFinished=\(manager.aptFinished) operationCount=\(manager.operationCount()) downloading=\(manager.downloadingPackages()) ready=\(manager.readyPackages()) installing=\(manager.installingPackages()) uninstalling=\(manager.uninstallingPackages()) verifyComplete=\(manager.verifyComplete())")
//        Thread.callStackSymbols.forEach{NSLog("SileoLog: updatePopup callstack=\($0)")}
        
        if manager.operationCount() == 0 {
            assert(manager.queueRunning == false)
            
            //requires async due the deadlock: dismissPopupController->(LNPopupController)->viewDidLayoutSubviews->updatePopup->dismissPopup on iphone mode on ipad
            DispatchQueue.main.async {
                hideRegardless()
            }
        }
        else {
            // The summary is updated independently of loaded download cells.
            // Keep a nonempty queue available even while waiting or failed.
            self.presentPopup(completion: completion)
        }
    }
    
    override var bottomDockingViewForPopupBar: UIView? {
        self.tabBar
    }
    
    override var defaultFrameForBottomDockingView: CGRect {
        NSLog("SileoLog: TabBarController.defaultFrameForBottomDockingView")
        var tabBarFrame = self.tabBar.frame
        tabBarFrame.origin.y = self.view.bounds.height - tabBarFrame.height
        if UIDevice.current.userInterfaceIdiom == .pad {
            tabBarFrame.origin.x = 0
            tabBarFrame.size.width = self.view.bounds.width
            if tabBarFrame.width >= ipadModeMinWidth {
                tabBarFrame.size.width -= 320
            }
        }
        return tabBarFrame
    }
    
    private var floatingInset: CGFloat { 10 }

    /// How far the floating tab bar keeps its first item from the capsule's
    /// edge. The queue bar's title is placed the same distance in, so the two
    /// line up whatever the bar's own margins happen to be. The measurement is
    /// kept, so the first queue bar of a launch is already in place instead of
    /// settling once the tab bar has laid out.
    private var floatingContentInset: CGFloat {
        if floatingSettled, let container = floatingBackground, container.frame.width > 0,
           let first = buttonsSortedByX().first {
            let firstX = first.convert(first.bounds, to: tabBar).minX
            let measured = firstX - container.frame.minX
            if measured > 10, measured < 60 {
                UserDefaults.standard.set(Double(measured), forKey: floatingContentInsetKey)
                return measured
            }
        }
        let saved = UserDefaults.standard.double(forKey: floatingContentInsetKey)
        return saved > 0 ? CGFloat(saved) : 20
    }
    private let floatingContentInsetKey = "FloatingTabBarContentInset"
    /// The queue bar's height for the floating tab bar, worked out once and kept
    /// for the size it was worked out on. Following the capsule's frame made it
    /// change whenever the tab bar was laid out again, and the framework animates
    /// every height it is given, which showed as the bar bouncing into place.
    private var floatingPopupTabBarHeightCache: CGFloat?
    private var floatingPopupTabBarHeightCacheSize: CGSize = .zero
    private var floatingPopupTabBarHeight: CGFloat {
        guard isFloatingEnabled else { return self.tabBar.frame.height }
        // The saved height stands even while the capsule is hidden with the
        // window open: a different value there would be put back on the bar as
        // it reappears, which is the bounce again.
        if let cached = floatingPopupTabBarHeightCache,
           floatingPopupTabBarHeightCacheSize == view.bounds.size {
            return cached
        }
        guard let container = floatingBackground, container.frame.height > 0 else {
            return self.tabBar.frame.height
        }
        let height = max(self.tabBar.frame.height, self.tabBar.bounds.height - container.frame.minY)
        floatingPopupTabBarHeightCache = height
        floatingPopupTabBarHeightCacheSize = view.bounds.size
        return height
    }

    /// The capsule reaches above the tab bar, into the queue bar that sits on
    /// it. The queue bar is lifted until its bottom edge meets the capsule's
    /// top edge, measured in window coordinates so no guess is involved.
    ///
    /// The queue bar lays its title a few points from its leading edge, which
    /// reads as cramped once the bar is a capsule. Its title view is moved
    /// right, and narrowed by the same amount, after every one of the bar's
    /// layout passes. The move is made without animation, so the text is
    /// already in place when the bar appears.
    static func applyFloatingPopupContentInset(to bar: LNPopupBar) {
        guard !TabBarController.popupIsOpen else { return }
        guard UIDevice.current.userInterfaceIdiom == .phone,
              UserDefaults.standard.bool(forKey: "FloatingTabBar", fallback: false) else {
            return
        }
        guard let inner = bar.toolbar.superview else { return }
        // The title starts where the first tab's icon and label start, measured
        // on the tab bar itself so the two line up whatever the bar's height or
        // item width has become.
        let capsuleInset = TabBarController.singleton?.floatingInset ?? 10
        let contentInset = TabBarController.singleton?.floatingContentInset ?? 20
        let target = TabBarController.singleton?.firstTabContentLeadingX(in: inner) ?? (capsuleInset + contentInset)
        let toolbar = bar.toolbar
        for sub in inner.subviews {
            if sub === toolbar { continue }
            // Only the title container gets a content inset. Plain UIViews
            // also include the press highlight, and our glass is a sibling.
            // Moving either leaves a differently shaded strip at the left.
            func containsLabel(_ view: UIView) -> Bool {
                view is UILabel || view.subviews.contains(where: containsLabel)
            }
            guard containsLabel(sub) else {
                if objc_getAssociatedObject(sub, &popupTitleShiftKey) != nil {
                    sub.transform = .identity
                    objc_setAssociatedObject(sub, &popupTitleShiftKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                }
                continue
            }
            // Where the bar itself lays this view out: a transform is kept by
            // every later layout pass, so the title is moved once and stays
            // there instead of being moved again on each pass.
            let naturalMinX = sub.center.x - sub.bounds.width / 2
            let delta = target - naturalMinX
            guard delta > 0.5, sub.bounds.width > target + 40 else { continue }
            let applied = objc_getAssociatedObject(sub, &popupTitleShiftKey) as? NSNumber
            if let applied = applied, abs(applied.doubleValue - Double(delta)) < 0.5 {
                continue
            }
            UIView.performWithoutAnimation {
                sub.transform = CGAffineTransform(translationX: delta, y: 0)
            }
            objc_setAssociatedObject(sub, &popupTitleShiftKey, NSNumber(value: Double(delta)), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    private static var popupBarLayoutHooked = false
    /// When the bar was hidden for the open window, so a close that never
    /// reported itself can still give it back.
    private var popupBarHiddenAt: Date?
    /// The open window's own material, put aside while it covers the screen.

    /// True while the queue is open as a window.
    static var popupIsOpen = false
    /// Our own capsule over the bar's material, so the bar itself keeps the
    /// framework's full-width frame.
    /// The capsule is the bar's own layer masked to an inset rounded rect: the
    /// material, its hairlines and its content are all cut to the shape, so
    /// nothing has to be hidden and nothing can cover it.

    /// The queue bar lays its content out itself, so the inset above has to
    /// run right after each of those passes.
    static func installPopupBarLayoutHook() {
        guard !popupBarLayoutHooked else { return }
        popupBarLayoutHooked = true
        guard let original = class_getInstanceMethod(LNPopupBar.self, #selector(UIView.layoutSubviews)),
              let inherited = class_getInstanceMethod(UIView.self, #selector(UIView.layoutSubviews)),
              method_getImplementation(original) != method_getImplementation(inherited),
              let replacement = class_getInstanceMethod(LNPopupBar.self, #selector(LNPopupBar.sileo_layoutSubviews)) else {
            return
        }
        method_exchangeImplementations(original, replacement)
    }

    /// The queue bar keeps the framework's full-width frame — the open window
    /// is measured from it — and takes its capsule from a view of our own laid
    /// over the bar's material.
    private func applyFloatingPopupShape() {
        guard popupIsPresented else { return }
        let collapsed = !TabBarController.popupIsOpen
        let bar = popupBar
        guard bar.bounds.height > 0, bar.bounds.height < view.bounds.height * 0.5 else { return }
        if isFloatingEnabled, collapsed, let container = floatingBackground, !container.isHidden {
            applyPopupCapsule()
        } else {
            removePopupCapsule()
        }
    }

    /// The bar's own layer is masked to an inset rounded rect, so its material
    /// becomes the capsule. The mask is kept on the bar and put back on every
    /// one of its layout passes, so a bar the framework lays out again is
    /// already the capsule — nothing has to adjust afterwards.
    private static let popupCapsuleMaskKey = malloc(1)!
    private static let popupCapsuleMaterialKey = malloc(1)!

    private static let popupToolbarBackdropKey = malloc(1)!
    private static let popupToolbarBackdropHiddenKey = malloc(1)!

    /// Keep the full capsule outside the toolbar's smaller backdrop bounds.
    /// The popup bar's geometry remains owned by LNPopupController.
    private static func updatePopupCapsuleMaterial(for bar: LNPopupBar, enabled: Bool) {
        var material = objc_getAssociatedObject(bar, popupCapsuleMaterialKey) as? SileoTabGlassView
        // Restore the original toolbar material when the capsule is disabled
        // or UIKit replaces its backdrop during a style change.
        let backdrop = bar.toolbar.subviews.first(where: {
            NSStringFromClass(type(of: $0)).contains("BarBackground")
        })
        let previous = objc_getAssociatedObject(bar, popupToolbarBackdropKey) as? UIView
        if let previous = previous, !enabled || previous !== backdrop {
            previous.isHidden = (objc_getAssociatedObject(bar, popupToolbarBackdropHiddenKey) as? NSNumber)?.boolValue ?? false
            objc_setAssociatedObject(bar, popupToolbarBackdropKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        guard enabled, let host = bar.toolbar.superview else {
            material?.removeFromSuperview()
            return
        }
        if let backdrop = backdrop {
            if previous !== backdrop {
                objc_setAssociatedObject(bar, popupToolbarBackdropKey, backdrop, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                objc_setAssociatedObject(bar, popupToolbarBackdropHiddenKey, NSNumber(value: backdrop.isHidden), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            backdrop.isHidden = true
        }
        if material == nil {
            let fresh = SileoTabGlassView()
            fresh.flatSurface = true
            objc_setAssociatedObject(bar, popupCapsuleMaterialKey, fresh, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            material = fresh
        }
        guard let material = material else { return }
        // The queue capsule matches the bar's surface, glass included.
        let liquid = UserDefaults.standard.bool(forKey: "LiquidGlassTabBar", fallback: false)
        material.tag = liquid ? GLASS_BLUR_TAG : 0
        material.liquidGlass = liquid
        if material.superview !== host {
            host.insertSubview(material, at: 0)
        } else {
            host.sendSubviewToBack(material)
        }
        let rect = bar.bounds.insetBy(dx: 10, dy: 0)
        // Only the decorative view is resized; never change the bar or toolbar.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        material.frame = host.convert(rect, from: bar)
        material.layoutIfNeeded()
        CATransaction.commit()
    }

    static func updateCapsuleMask(for bar: LNPopupBar) {
        let floating = UIDevice.current.userInterfaceIdiom == .phone
            && UserDefaults.standard.bool(forKey: "FloatingTabBar", fallback: false)
        let shouldShape = floating && bar.bounds.height > 0
        updatePopupCapsuleMaterial(for: bar, enabled: shouldShape)
        guard shouldShape else {
            if let mask = objc_getAssociatedObject(bar, popupCapsuleMaskKey) as? CAShapeLayer,
               bar.layer.mask === mask {
                bar.layer.mask = nil
            }
            return
        }
        var mask = objc_getAssociatedObject(bar, popupCapsuleMaskKey) as? CAShapeLayer
        if mask == nil {
            let fresh = CAShapeLayer()
            objc_setAssociatedObject(bar, popupCapsuleMaskKey, fresh, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            mask = fresh
        }
        guard let mask = mask else { return }
        if bar.layer.mask !== mask {
            bar.layer.mask = mask
        }
        if mask.frame != bar.bounds {
            mask.frame = bar.bounds
        }
        let rect = bar.bounds.insetBy(dx: 10, dy: 0)
        mask.path = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).cgPath
    }

    private func applyPopupCapsule() {
        TabBarController.updateCapsuleMask(for: popupBar)
    }

    /// The bar as the framework lays it out: full width, its own material.
    private func resetFloatingPopupShape() {
        removePopupCapsule()
    }

    private func removePopupCapsule() {
        TabBarController.updateCapsuleMask(for: popupBar)
    }

    /// The lift the bar needs so its bottom edge meets the capsule's top edge.
    /// Worked out on a bar that is already laid out, and only kept in memory:
    /// a value from an earlier run must never be applied to a different layout.
    static var popupBarLift: CGFloat?
    static var popupBarLiftSize: CGSize = .zero

    private func updateFloatingPopupOffset() {
        guard !usesFixedQueue else { return }
        // The lift is a correction to where the bar sits, not a move to watch:
        // applied inside the framework's own animation it slid the bar up and
        // let the animation carry it back down, which is the bounce.
        func reset() {
            if self.popupBar.transform != .identity {
                UIView.performWithoutAnimation {
                    self.popupBar.transform = .identity
                }
            }
        }
        guard popupIsPresented else { return }
        // The framework's own state stays `.open` for a moment after the window
        // has gone, and believing it is what kept the tab bar's capsule hidden.
        // The window is measured by its top edge instead.
        guard isFloatingEnabled else {
            reset()
            resetFloatingPopupShape()
            return
        }
        // While the queue is open as a window the bar belongs to the framework:
        // moving it here is what used to leave a strip of it on screen. The
        // capsule stays on the bar meanwhile, so it is already there when the
        // bar comes back.
        guard !TabBarController.popupIsOpen else {
            reset()
            return
        }
        guard let container = floatingBackground, !container.isHidden,
              popupBar.bounds.height > 0,
              popupBar.bounds.height < view.bounds.height * 0.5 else {
            reset()
            return
        }
        applyFloatingPopupShape()
        // Measured once, when the bar first appears; afterwards the saved
        // distance is used as it is.
        if TabBarController.popupBarLift == nil
            || TabBarController.popupBarLiftSize != view.bounds.size {
            _ = measurePopupBarLift(on: container)
        }
        let target = CGAffineTransform(translationX: 0, y: -(TabBarController.popupBarLift ?? 0))
        if popupBar.transform != target {
            UIView.performWithoutAnimation {
                popupBar.transform = target
            }
        }
        // Written out so the geometry can be read back from outside the app
        // while the bar is wrong; removed once it is right.
        let capsuleTop = container.convert(CGPoint.zero, to: nil).y
        let barBottom = popupBar.convert(CGPoint(x: 0, y: popupBar.bounds.height), to: nil).y
        let diag = String(format: "capsuleTop=%.1f barBottom=%.1f barY=%.1f barH=%.1f tabBarY=%.1f tabBarH=%.1f containerY=%.1f containerH=%.1f lift=%.1f screenH=%.1f tabBarHeight=%.1f tx=%.1f",
                          capsuleTop, barBottom,
                          popupBar.frame.origin.y, popupBar.bounds.height,
                          tabBar.frame.origin.y, tabBar.frame.height,
                          container.frame.origin.y, container.frame.height,
                          TabBarController.popupBarLift ?? 0, view.bounds.height, popupBar.tabBarHeight,
                          popupBar.transform.ty)
        if UserDefaults.standard.string(forKey: "DebugQueueGeometry") != diag {
            UserDefaults.standard.set(diag, forKey: "DebugQueueGeometry")
            NSLog("SileoLog: queue \(diag)")
        }
    }

    /// Measures the lift on a bar that is already laid out and keeps it.
    private func measurePopupBarLift(on container: UIView) -> CGFloat {
        let previous = popupBar.transform
        popupBar.transform = .identity
        let capsuleTop = container.convert(CGPoint.zero, to: nil).y
        let barBottom = popupBar.convert(CGPoint(x: 0, y: popupBar.bounds.height), to: nil).y
        popupBar.transform = previous
        let lift = max(0, barBottom - capsuleTop + 10)
        TabBarController.popupBarLift = lift
        TabBarController.popupBarLiftSize = view.bounds.size
        NSLog("SileoLog: popupBarLift=\(lift) capsuleTop=\(capsuleTop) barBottom=\(barBottom)")
        return lift
    }
    private var floatingRetryCount = 0
    private var popupBarRevealWork: DispatchWorkItem?
    private var popupIsClosing = false

    /// Gives the queue bar back once the window has landed. It stays transparent
    /// until then, and the pass that puts its height, lift and capsule in place
    /// runs without animation just before it is shown: a bar made visible any
    /// earlier was laid out again by the framework while it could be seen, which
    /// is the bounce that used to happen as the window closed.
    private func revealPopupBarAfterClose() {
        popupIsClosing = false
        popupBarRevealWork?.cancel()
        popupBar.isHidden = false
        popupBar.alpha = 0
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.popupIsPresented,
                  !self.popupIsClosing, !TabBarController.popupIsOpen else { return }
            UIView.performWithoutAnimation {
                self.floatingRetryCount = 0
                self.applyFloatingStyle()
                TabBarController.applyFloatingPopupContentInset(to: self.popupBar)
                self.popupBar.setNeedsLayout()
                self.popupBar.layoutIfNeeded()
                // Closing lays the bar out again in the framework's docking
                // coordinates. The first presentation's lift is no longer
                // necessarily valid. Recalibrate once, while still invisible,
                // against the same capsule edge and gap used on presentation.
                if self.isFloatingEnabled, let container = self.floatingBackground,
                   !container.isHidden, self.popupBar.bounds.height > 0 {
                    _ = self.measurePopupBarLift(on: container)
                    self.updateFloatingPopupOffset()
                }
                self.popupBar.alpha = 1
                // Whatever the window's landing left behind at the bottom goes
                // with it; it is shown again when the queue is opened.
                self.popupContentView.isHidden = true
            }
        }
        popupBarRevealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func cancelPopupBarReveal() {
        popupBarRevealWork?.cancel()
        popupBarRevealWork = nil
    }

    private var floatingBackground: UIView?
    /// Where the first tab's icon and label start, in the coordinates of the
    /// view given. The queue bar's title is put on that line.
    func firstTabContentLeadingX(in view: UIView) -> CGFloat? {
        let buttons = buttonsSortedByX()
        guard let first = buttons.first else { return nil }
        var union = CGRect.null
        for sub in first.subviews {
            let name = String(describing: type(of: sub))
            guard sub is UIImageView || sub is UILabel || name.contains("ImageView") else { continue }
            union = union.union(tabBar.convert(sub.bounds, from: sub))
        }
        guard !union.isNull, union.width > 0 else { return nil }
        return view.convert(CGPoint(x: union.minX, y: 0), from: tabBar).x
    }

    /// The highlight that rides with the selected tab, drawn over the capsule.
    private var selectionPill: UIView?
    /// Where the pill is heading, so a layout pass does not cut its slide short.
    private var selectionPillTarget: CGRect?
    /// The tab the pill was last put on, so a change made without the delegate
    /// call — the search tab is the app's own control — still slides.
    private var lastPillIndex: Int?
    private var pillAnimationGeneration = 0
    private var floatingAppearance: UITabBarAppearance?
    private var floatingItemWidth: CGFloat = 0
    private var floatingRefreshPending = false
    private var floatingSettled = false
    private var floatingTrusted = false
    private var floatingTrustedReselected = false
    /// True while a list under the bar is being dragged or is still flinging.
    private var floatingBarFaded = false
    /// False until the first calibration has placed the items; the bar stays
    /// invisible meanwhile, as it always has on a cold launch.
    private var floatingBarRevealed = true
    /// How far the bar steps back while the list under it moves.
    private let floatingFadedAlpha: CGFloat = 0.75
    /// Every drag passes under this pan, so a list whose scroll view never
    /// announced itself still quiets the bar while it moves.
    private lazy var scrollFadePan: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(scrollFadePanChanged(_:)))
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        return pan
    }()
    private let floatingItemWidthKey = "FloatingTabBarCalibratedItemWidth"
    private let floatingBarWidthKey = "FloatingTabBarCalibratedBarWidth"
    private var floatingReferenceWidth: CGFloat {
        self.tabBar.bounds.width > 0 ? self.tabBar.bounds.width : self.view.bounds.width
    }

    private func revealFloatingTabBar(save: Bool = true) {
        floatingSettled = true
        if save, floatingItemWidth > 0 {
            UserDefaults.standard.set(Double(floatingItemWidth), forKey: floatingItemWidthKey)
            UserDefaults.standard.set(Double(floatingReferenceWidth), forKey: floatingBarWidthKey)
        }
        // The window covers the tab bar; it must not fade back in over it.
        guard !TabBarController.popupIsOpen else { return }
        guard !floatingBarRevealed else { return }
        floatingBarRevealed = true
        updateFloatingBarAlpha(animated: true)
    }

    /// The bar is fully opaque at rest. While a list under it moves it steps
    /// back, as the chat's composer does in Luros: never hidden, only quiet,
    /// so a tap on the bar still lands while the reader is scrolling. The
    /// queue card above it belongs to the same cluster and goes with it.
    private func setFloatingBarFaded(_ faded: Bool) {
        guard floatingBarFaded != faded else { return }
        floatingBarFaded = faded
        if isFloatingEnabled, floatingBackground != nil {
            updateFloatingBarAlpha(animated: true)
        }
        updateFixedQueueAlpha(animated: true)
    }

    @objc private func scrollFadePanChanged(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            // The finger may be on a cell or on a web view's content: the
            // scroll views are up the chain, and only a moving one counts.
            for scrollView in scrollViews(under: gesture.location(in: view)) {
                SileoScrollWatcher.shared.began(scrollView)
            }
        case .ended, .cancelled, .failed:
            SileoScrollWatcher.shared.ended()
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === scrollFadePan || otherGestureRecognizer === scrollFadePan
    }

    private func scrollViews(under point: CGPoint) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var candidate = view.hitTest(point, with: nil)
        while let current = candidate {
            if let scrollView = current as? UIScrollView,
               !found.contains(where: { $0 === scrollView }) {
                found.append(scrollView)
            }
            candidate = current.superview
        }
        return found
    }

    private func updateFixedQueueAlpha(animated: Bool) {
        guard usesFixedQueue else { return }
        let target: CGFloat = floatingBarFaded ? floatingFadedAlpha : 1
        guard abs(fixedQueue.alpha - target) > 0.001 else { return }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            fixedQueue.layer.removeAllAnimations()
            fixedQueue.alpha = target
            return
        }
        UIView.animate(withDuration: 0.2, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.fixedQueue.alpha = target
        }
    }

    private func updateFloatingBarAlpha(animated: Bool) {
        let target: CGFloat
        if !isFloatingEnabled {
            target = 1
        } else if !floatingBarRevealed {
            // Still being calibrated: the bar has no business showing yet.
            target = 0
        } else {
            target = floatingBarFaded ? floatingFadedAlpha : 1
        }
        guard abs(tabBar.alpha - target) > 0.001 else { return }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            tabBar.layer.removeAllAnimations()
            tabBar.alpha = target
            return
        }
        UIView.animate(withDuration: 0.2, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.tabBar.alpha = target
        }
    }
    private var originalStandardAppearance: UITabBarAppearance?
    private var originalScrollEdgeAppearance: UITabBarAppearance?

    private var isFloatingEnabled: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && UserDefaults.standard.bool(forKey: "FloatingTabBar", fallback: false)
    }

    @objc private func floatingTabBarChanged() {
        // The capsule's size may have changed with the style: the bar's height
        // is worked out again for it.
        floatingPopupTabBarHeightCache = nil
        floatingPopupTabBarHeightCacheSize = .zero
        TabBarController.popupBarLift = nil
        TabBarController.popupBarLiftSize = .zero
        if popupIsPresented {
            self.popupBar.tabBarHeight = floatingPopupTabBarHeight
        }
        self.view.setNeedsLayout()
        self.view.layoutIfNeeded()
    }

    @objc private func liquidGlassChanged() {
        applyLiquidGlassSetting()
    }

    /// The floating bar's surface follows its own switch: the sampled glass
    /// when it is on, the opaque surface the bar has otherwise.
    private func applyLiquidGlassSetting() {
        let enabled = UserDefaults.standard.bool(forKey: "LiquidGlassTabBar", fallback: false)
        if let container = floatingBackground {
            // The system material keeps its own filters only inside a glass-tagged
            // capsule; the blur rebuilds its backdrop when the effect is set.
            container.tag = enabled ? GLASS_BLUR_TAG : 0
            if let blur = container.viewWithTag(1) as? SileoTabGlassView {
                blur.liquidGlass = enabled
            }
        }
        if let material = objc_getAssociatedObject(popupBar, TabBarController.popupCapsuleMaterialKey) as? SileoTabGlassView {
            material.tag = enabled ? GLASS_BLUR_TAG : 0
            material.liquidGlass = enabled
        }
    }

    // Icon image view of a tab button, ignoring badge views (items with badges nest their views differently)
    private func iconImageView(in view: UIView) -> UIImageView? {
        var best: UIImageView?
        func walk(_ v: UIView) {
            for sub in v.subviews {
                if String(describing: type(of: sub)).contains("Badge") { continue }
                if let imageView = sub as? UIImageView, imageView.bounds.width > 12 {
                    if best == nil || imageView.bounds.width * imageView.bounds.height > best!.bounds.width * best!.bounds.height {
                        best = imageView
                    }
                }
                walk(sub)
            }
        }
        walk(view)
        return best
    }

    private func buttonsSortedByX() -> [UIView] {
        var result: [UIView] = []
        func walk(_ v: UIView) {
            for sub in v.subviews {
                if String(describing: type(of: sub)).contains("TabBarButton") { result.append(sub) } else { walk(sub) }
            }
        }
        walk(self.tabBar)
        return result.sorted { $0.frame.midX < $1.frame.midX }
    }

    private func animateSelectedIcon() {
        guard isFloatingEnabled else { return }
        // The pill always follows the tab, whether or not an icon view can be
        // found for the animation below.
        positionSelectionPill(animated: true)
        let buttons = buttonsSortedByX()
        let index = self.selectedIndex
        guard index < buttons.count, let icon = iconImageView(in: buttons[index]) else { return }
        playIconAnimation(for: index, on: icon)
    }

    /// The highlight behind the selected tab: a pill of our own, drawn over the
    /// capsule, so it can slide from one tab to the next.
    private func ensureSelectionPill(in container: UIView, above blur: UIView) {
        guard selectionPill == nil else { return }
        let pill = SileoTabGlassView()
        pill.flatSurface = true
        // A little thicker than the bar, so the capsule still reads on top of
        // the frosted material instead of melting into it.
        pill.frostEmphasis = 1
        pill.isUserInteractionEnabled = false
        container.insertSubview(pill, aboveSubview: blur)
        selectionPill = pill
    }

    /// Puts the pill on the selected tab, springing over from the old one when
    /// the tab changed. It is a wide ellipse: it spans the room between the
    /// neighbouring items, and meets the round ends of the capsule at the ends.
    private func positionSelectionPill(animated: Bool) {
        guard isFloatingEnabled,
              let container = floatingBackground,
              let pill = selectionPill,
              !container.isHidden,
              container.bounds.width > 0 else {
            return
        }
        let index = selectedIndex
        // The item centres, measured from the buttons that are there. The search
        // tab is a control of the app's own, not a tab bar button, so a missing
        // one is worked out from the bar's own item width and centred layout —
        // otherwise the pill has nowhere to slide to.
        let buttons = buttonsSortedByX()
        let itemCount = max(tabBar.items?.count ?? buttons.count, buttons.count)
        guard itemCount > 0, index < itemCount else { return }
        var centres: [CGFloat]
        if buttons.count == itemCount {
            centres = buttons.map { container.convert($0.frame, from: tabBar).midX }
        } else if floatingItemWidth > 0 {
            let pitch = floatingItemWidth
            let middle = container.bounds.midX
            centres = (0..<itemCount).map { middle + (CGFloat($0) - CGFloat(itemCount - 1) / 2) * pitch }
        } else if buttons.count > 1 {
            let pitch = (buttons[buttons.count - 1].frame.midX - buttons[0].frame.midX) / CGFloat(buttons.count - 1)
            centres = buttons.map { container.convert($0.frame, from: tabBar).midX }
            let first = centres[0]
            centres = (0..<itemCount).map { first + CGFloat($0) * pitch }
        } else {
            return
        }
        guard index < centres.count else { return }
        let pitch = centres.count > 1
            ? (centres[centres.count - 1] - centres[0]) / CGFloat(centres.count - 1)
            : container.bounds.width / CGFloat(itemCount)
        // The same sliver all round: the height leaves it above and below, and
        // the first and last tabs keep it from the capsule's own ends. In
        // between, the pill is centred on its tab. The items' side margin is
        // chosen so the end tabs sit on the middle of those end pills.
        let gap: CGFloat = 3
        let width = min(max(30, pitch * 1.35), container.bounds.width - gap * 2)
        let height = max(20, container.bounds.height - gap * 2)
        guard width > 30, height > 10 else { return }
        var x = centres[index] - width / 2
        if index == 0 { x = gap }
        if index == itemCount - 1 { x = container.bounds.width - gap - width }
        let target = CGRect(x: x, y: gap, width: width, height: height)
        // A tab can change without the delegate telling us — the search tab is
        // the app's own control — so the pill slides whenever the tab it was
        // last put on is not the one selected now.
        let changed = lastPillIndex != nil && lastPillIndex != index
        lastPillIndex = index
        if selectionPillTarget == target, !changed, !animated { return }
        selectionPillTarget = target
        let currentCenter = pill.layer.presentation()?.position ?? pill.center
        pill.layer.removeAllAnimations()
        pill.bounds = CGRect(origin: .zero, size: target.size)
        pill.layer.cornerRadius = target.height / 2
        pill.center = CGPoint(x: currentCenter.x, y: target.midY)
        if (animated || changed), !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.32, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                pill.center = CGPoint(x: target.midX, y: target.midY)
            }
        } else {
            pill.frame = target
            pill.layer.cornerRadius = target.height / 2
        }
    }

    // Per-tab icon animations: featured, changes, sources, packages, search
    private func playIconAnimation(for index: Int, on icon: UIView) {
        let layer = icon.layer
        layer.removeAllAnimations()
        func keyframes(_ keyPath: String, _ values: [CGFloat], _ duration: CFTimeInterval) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.duration = duration
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(values.count - 1, 1))
            layer.add(animation, forKey: keyPath)
        }
        switch index {
        case 0: // star: spin and pop
            keyframes("transform.rotation.z", [0, CGFloat.pi * 2], 0.6)
            keyframes("transform.scale", [1, 1.3, 1], 0.6)
        case 1: // changes: wiggle
            keyframes("transform.rotation.z", [0, -0.35, 0.3, -0.2, 0.1, 0], 0.55)
        case 2: // globe: roll around
            keyframes("transform.rotation.z", [0, CGFloat.pi * 2], 0.7)
        case 3: // packages: drop and bounce
            keyframes("transform.translation.y", [-14, 4, -5, 0], 0.55)
            keyframes("transform.scale", [0.85, 1.1, 1], 0.55)
        case 4: // search: sweep like looking around
            keyframes("transform.rotation.z", [0, -0.5, 0.5, -0.25, 0], 0.6)
            keyframes("transform.scale", [1, 1.2, 1], 0.6)
        default:
            keyframes("transform.scale", [1, 1.25, 1], 0.4)
        }
    }

    private func applyFloatingStyle() {
        guard isFloatingEnabled else {
            if let container = floatingBackground {
                container.removeFromSuperview()
                floatingBackground = nil
                selectionPill = nil
                selectionPillTarget = nil
                lastPillIndex = nil
                floatingAppearance = nil
                floatingItemWidth = 0
                floatingRefreshPending = false
                floatingSettled = false
                floatingTrusted = false
                floatingTrustedReselected = false
                UserDefaults.standard.removeObject(forKey: floatingItemWidthKey)
                UserDefaults.standard.removeObject(forKey: floatingBarWidthKey)
                floatingBarFaded = false
                floatingBarRevealed = true
                self.fixedQueue.layer.removeAllAnimations()
                self.fixedQueue.alpha = 1
                self.tabBar.layer.removeAllAnimations()
                self.tabBar.alpha = 1
                self.tabBar._blurEnabled = true
                self.tabBar.standardAppearance = originalStandardAppearance ?? UITabBarAppearance()
                self.tabBar.scrollEdgeAppearance = originalScrollEdgeAppearance
                self.tabBar.itemWidth = 0
                self.tabBar.itemSpacing = 0
                self.popupBar.transform = .identity
                applyFloatingPopupShape()
            }
            return
        }
        if floatingBackground == nil {
            originalStandardAppearance = self.tabBar.standardAppearance
            originalScrollEdgeAppearance = self.tabBar.scrollEdgeAppearance
            let appearance = UITabBarAppearance()
            appearance.configureWithTransparentBackground()
            self.tabBar.standardAppearance = appearance
            self.tabBar.scrollEdgeAppearance = appearance
            floatingAppearance = appearance
            var cached = CGFloat(UserDefaults.standard.double(forKey: floatingItemWidthKey))
            let cachedBarWidth = CGFloat(UserDefaults.standard.double(forKey: floatingBarWidthKey))
            // A calibration only holds for the bar width it was measured at
            if floatingReferenceWidth > 0, abs(cachedBarWidth - floatingReferenceWidth) > 1 { cached = 0 }
            if cached > 0 {
                floatingTrusted = true
                // Reuse the saved calibration so the bar appears in its final layout immediately
                floatingItemWidth = cached
                appearance.stackedItemPositioning = .centered
                appearance.stackedItemWidth = cached
                appearance.stackedItemSpacing = 0
                self.tabBar.standardAppearance = appearance
                self.tabBar.scrollEdgeAppearance = appearance
                floatingSettled = true
            } else {
                // Hide until item metrics have been corrected, to avoid a visible shrink
                floatingSettled = false
                floatingBarRevealed = false
                self.tabBar.layer.removeAllAnimations()
                self.tabBar.alpha = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    if let self = self, self.isFloatingEnabled { self.revealFloatingTabBar(save: false) }
                }
            }

            let container = UIView()
            container.isUserInteractionEnabled = false
            let blur = SileoTabGlassView()
            blur.flatSurface = true
            blur.tag = 1
            blur.clipsToBounds = true
            blur.layer.cornerCurve = .continuous
            container.addSubview(blur)
            self.tabBar.insertSubview(container, at: 0)
            floatingBackground = container
        }
        guard let container = floatingBackground, let blur = container.viewWithTag(1) else { return }
        // Scaled down so the highlight pill can nearly fill the bar: a tall bar
        // is what squeezed the pill into a circle.
        let barHeight: CGFloat = 64
        // Center the capsule on the visible icon+label row so top/bottom spacing is equal
        var rowMids: [CGFloat] = []
        var colMids: [CGFloat] = []
        func collect(_ view: UIView) {
            for sub in view.subviews {
                if String(describing: type(of: sub)).contains("TabBarButton") {
                    let content = sub.subviews.filter { $0 is UIImageView || $0 is UILabel || String(describing: type(of: $0)).contains("ImageView") }
                    let union = content.reduce(CGRect.null) { $0.union($1.frame) }
                    let rect = union.isNull ? sub.bounds : union
                    rowMids.append(self.tabBar.convert(rect, from: sub).midY)
                    colMids.append(self.tabBar.convert(sub.bounds, from: sub).midX)
                } else {
                    collect(sub)
                }
            }
        }
        collect(self.tabBar)
        guard !rowMids.isEmpty else {
            // Buttons are not laid out yet (cold launch); hide the capsule and retry shortly
            container.isHidden = true
            if floatingRetryCount < 20 {
                floatingRetryCount += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.applyFloatingStyle() }
            }
            return
        }
        floatingRetryCount = 0
        container.isHidden = !usesFixedQueue && TabBarController.popupIsOpen
        let itemMidY = rowMids.reduce(0, +) / CGFloat(rowMids.count)
        let frame = CGRect(x: floatingInset, y: itemMidY - barHeight / 2, width: self.tabBar.bounds.width - floatingInset * 2, height: barHeight)
        container.frame = frame
        if !usesFixedQueue, popupIsPresented, self.popupBar.tabBarHeight != floatingPopupTabBarHeight {
            self.popupBar.tabBarHeight = floatingPopupTabBarHeight
        }
        updateFloatingPopupOffset()
        blur.frame = container.bounds
        blur.layer.cornerRadius = barHeight / 2
        self.tabBar.sendSubviewToBack(container)
        ensureSelectionPill(in: container, above: blur)
        positionSelectionPill(animated: false)
        applyLiquidGlassSetting()

        // The system adds its own padding between items, so measure the real pitch
        // and correct itemWidth until five items evenly fill the capsule with a small side margin
        let count = CGFloat(max(self.tabBar.items?.count ?? 1, 1))
        let spacing: CGFloat = 0
        // The end tabs are meant to sit in the middle of the end pills, which
        // are pinned to the capsule's ends: 14 points of side margin does that
        // for five items, where 20 left them too far in.
        let sideMargin: CGFloat = 14
        let targetPitch = (frame.width - sideMargin * 2) / count
        // Skip correction while a previous change has not been laid out yet, otherwise it would overshoot
        guard !floatingRefreshPending else { return }
        var itemWidth = floatingItemWidth > 0 ? floatingItemWidth : targetPitch.rounded(.down)
        let sortedMids = colMids.sorted()
        if sortedMids.count >= 2, let first = sortedMids.first, let last = sortedMids.last {
            let actualPitch = (last - first) / CGFloat(sortedMids.count - 1)
            if abs(actualPitch - targetPitch) <= 1 {
                floatingTrusted = false
                revealFloatingTabBar()
            } else if floatingTrusted && !floatingTrustedReselected {
                // The saved width is right; the system just has not re-read it yet, so only relayout once
                floatingTrustedReselected = true
                reselectToRefreshItemMetrics()
                return
            } else {
                floatingTrusted = false
                itemWidth = max(20, (itemWidth + targetPitch - actualPitch).rounded(.down))
            }
        }
        // On iOS 13+ the legacy itemWidth/itemSpacing/itemPositioning are overridden by the
        // appearance's stacked* values, so they must be set on the appearance itself
        if let appearance = floatingAppearance, floatingItemWidth != itemWidth || appearance.stackedItemPositioning != .centered {
            floatingItemWidth = itemWidth
            appearance.stackedItemPositioning = .centered
            appearance.stackedItemWidth = itemWidth
            appearance.stackedItemSpacing = spacing
            self.tabBar.standardAppearance = appearance
            self.tabBar.scrollEdgeAppearance = appearance
            // UITabBar only re-reads stacked item metrics on a selection change, so re-select the current tab (tabBar.selectedItem must not be touched directly)
            reselectToRefreshItemMetrics()
        }
    }

    private func reselectToRefreshItemMetrics() {
        floatingRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.selectedIndex = self.selectedIndex
            self.tabBar.setNeedsLayout()
            self.tabBar.layoutIfNeeded()
            self.floatingRefreshPending = false
            self.tabBar.setNeedsLayout()
        }
    }

    override var insetsForBottomDockingView: UIEdgeInsets {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if self.view.bounds.width < ipadModeMinWidth {
                return .zero
            }
            return UIEdgeInsets(top: self.tabBar.frame.height, left: self.view.bounds.width - 320, bottom: 0, right: 0)
        }
        return .zero
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        updateSileoColors()
    }
    
    @objc func updateSileoColors() {
        if UIColor.isDarkModeEnabled {
            self.popupBar.systemBarStyle = .black
            self.popupBar.toolbar.barStyle = .black
        } else {
            self.popupBar.systemBarStyle = .default
            self.popupBar.toolbar.barStyle = .default
        }
        if popupIsPresented {
            updateQueueSummary()
        }
    }
    
    // MARK: - Queue state

    /// The bar is tapped to open the queue: hide it right away.
    @objc private func popupBarTapped() {
        guard popupBar.popupOpenGestureRecognizer.state == .ended else { return }
        dismissTaskPeek()
        TabBarController.popupIsOpen = true
        popupBar.isHidden = true
        popupBarHiddenAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            if self.popupPresentationState != .open {
                TabBarController.popupIsOpen = false
                self.popupBar.isHidden = false
                self.popupBarHiddenAt = nil
            }
        }
    }

    @objc func popupPresentationController(_ popupPresentationController: UIViewController,
                                           willOpenPopupWithContentController popupContentController: UIViewController,
                                           animated: Bool) {
        // The capsule belongs to the collapsed bar; the open window must not
        // keep its inset frame or its rounding. The bar itself is hidden for
        // the duration, or it shows above the window as it is pushed up.
        popupIsClosing = false
        dismissTaskPeek()
        cancelPopupBarReveal()
        TabBarController.popupIsOpen = true
        popupBar.isHidden = true
        popupBarHiddenAt = Date()
        popupContentView.isHidden = false
    }

    @objc func popupPresentationController(_ popupPresentationController: UIViewController,
                                           didOpenPopupWithContentController popupContentController: UIViewController,
                                           animated: Bool) {
        // Once the window covers the screen the bar has no business showing:
        // whatever the opening animation did with it, it goes now.
        TabBarController.popupIsOpen = true
        popupBar.isHidden = true
        popupBarHiddenAt = Date()
    }

    @objc func popupPresentationController(_ popupPresentationController: UIViewController,
                                           willClosePopupWithContentController popupContentController: UIViewController,
                                           animated: Bool) {
        // The bar has to be there, in its own frame, for the window to land on
        // it — hidden, the window stops halfway and leaves its top behind. It
        // is kept transparent meanwhile so none of that landing is seen.
        popupIsClosing = true
        cancelPopupBarReveal()
        TabBarController.popupIsOpen = false
        popupBar.isHidden = false
        popupBar.alpha = 0
        popupBarHiddenAt = nil
        tabBar.isHidden = false
        applyFloatingStyle()
    }

    @objc func popupPresentationController(_ popupPresentationController: UIViewController,
                                           didClosePopupWithContentController popupContentController: UIViewController,
                                           animated: Bool) {
        TabBarController.popupIsOpen = false
        popupBarHiddenAt = nil
        tabBar.isHidden = false
        revealPopupBarAfterClose()
    }

    /// The popup state the framework reports does not change on every route
    /// into the window, so the window is measured instead: an open one has its
    /// top edge at the top of the screen, a closed one sits at the bottom. The
    /// queue bar and the tab bar step aside while it is open, and come back
    /// when it closes.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === downloadsController else { return }
        finishFixedTaskClose()
    }

    private func updatePopupOpenState() {
        guard !usesFixedQueue else { return }
        // Crossing half the screen is not a completed dismissal. Hiding the
        // gesture's view here cancels the interactive pan, leaving it stranded.
        let panState = popupContentView.popupInteractionGestureRecognizer.state
        guard !popupIsClosing, panState != .began, panState != .changed else { return }
        // The window's top edge, not its height: while it closes the content
        // view keeps its height for a moment, which made the bar believe the
        // window was still open and stripped its capsule.
        let open = popupIsPresented && popupContentView.frame.minY < view.bounds.height * 0.5
        guard open != TabBarController.popupIsOpen else { return }
        TabBarController.popupIsOpen = open
        // Out of sight while the window is open: hiding does not lay the bar
        // out, so it comes back with the frame and the height install gave it.
        popupBar.isHidden = open
        popupBar.alpha = 1
        tabBar.isHidden = open
        popupContentView.isHidden = !open
        if open {
            cancelPopupBarReveal()
            popupBarHiddenAt = Date()
        } else {
            popupBarHiddenAt = nil
            // Present but unseen, so the window has something to land on; it is
            // shown once it has landed and its place is settled.
            revealPopupBarAfterClose()
        }
    }
    override func viewDidLayoutSubviews() {
        NSLog("SileoLog: TabBarController.viewDidLayoutSubviews")
        super.viewDidLayoutSubviews()
        
        self.tabBar.itemPositioning = .centered
        updatePopupOpenState()
        applyFloatingStyle()
        if !usesFixedQueue { applyFloatingPopupShape() }
        layoutFixedQueue()
        layoutTaskPeek()
        if UIDevice.current.userInterfaceIdiom == .pad {
            self.updatePopup(animated: false)
        }
    }
    
    public func displayError(_ string: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.displayError(string)
            }
            return
        }
        let alertController = UIAlertController(title: String(localizationKey: "Unknown", type: .error), message: string, preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: String(localizationKey: "OK"), style: .default))
        self.present(alertController, animated: true, completion: nil)
    }
}

/// A local overlay: it never changes the popup bar's frame or presents it again.
private final class SileoTaskPeekView: UIView {
    let card = UIView()
    let heading = UILabel()
    var onDismiss: (() -> Void)?
    var onOpen: (() -> Void)?
    private let stack = UIStackView()
    private let scroll = UIScrollView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let ring = UIImageView()
    private let activity = UIActivityIndicatorView(style: .medium)
    private var rowLabels: [UILabel] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityViewIsModal = true
        let outside = UIButton(type: .custom)
        outside.frame = bounds
        outside.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        outside.backgroundColor = UIColor.black.withAlphaComponent(0.08)
        outside.accessibilityLabel = String(localizationKey: "Deck_Collapse")
        outside.addTarget(self, action: #selector(close), for: .touchUpInside)
        addSubview(outside)
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 26
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        addSubview(card)
        card.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -18),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -36)
        ])
        heading.text = String(localizationKey: "Deck_Peek_Title")
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.numberOfLines = 0
        stack.addArrangedSubview(heading)
        let summary = UIStackView(arrangedSubviews: [ring, titleLabel, activity])
        summary.spacing = 10
        summary.alignment = .center
        ring.widthAnchor.constraint(equalToConstant: 40).isActive = true
        ring.heightAnchor.constraint(equalToConstant: 40).isActive = true
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(summary)
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        detailLabel.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(detailLabel)
        for _ in 0..<3 {
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 2
            stack.addArrangedSubview(label)
            rowLabels.append(label)
        }
        let open = UIButton(type: .system)
        open.setTitle(String(localizationKey: "Deck_Open"), for: .normal)
        open.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        open.titleLabel?.adjustsFontForContentSizeCategory = true
        open.titleLabel?.numberOfLines = 0
        open.backgroundColor = .tertiarySystemFill
        open.layer.cornerRadius = 18
        open.contentEdgeInsets = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        open.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        open.addTarget(self, action: #selector(openFullWindow), for: .touchUpInside)
        stack.addArrangedSubview(open)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(title: String, detail: String, rows: [String], image: UIImage, failed: Bool, active: Bool) {
        activity.isHidden = !active
        if active { activity.startAnimating() } else { activity.stopAnimating() }
        titleLabel.text = title
        titleLabel.textColor = failed ? .systemRed : .label
        detailLabel.text = detail
        detailLabel.isHidden = detail.isEmpty
        ring.image = image
        for (index, label) in rowLabels.enumerated() {
            label.text = index < rows.count ? rows[index] : nil
            label.isHidden = index >= rows.count
        }
    }

    func layoutCard(bottom: CGFloat, safeArea: UIEdgeInsets) {
        let width = min(440, max(0, bounds.width - safeArea.left - safeArea.right - 20))
        let top = safeArea.top + 10
        let bottom = min(bounds.height - safeArea.bottom, max(top + 44, bottom))
        let fitting = stack.systemLayoutSizeFitting(
            CGSize(width: max(0, width - 36), height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        let height = min(max(44, bottom - top), fitting.height + 36)
        // Bounds/center remain stable while the entrance transform animates.
        card.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        card.center = CGPoint(x: bounds.midX, y: bottom - height / 2)
        scroll.frame = card.bounds
    }

    @objc private func close() { onDismiss?() }
    @objc private func openFullWindow() { onOpen?() }
    override func accessibilityPerformEscape() -> Bool {
        onDismiss?()
        return true
    }
}

extension LNPopupBar {
    /// Exchanged with the bar's own layoutSubviews, so it runs right after the
    /// bar has placed its content.
    @objc func sileo_layoutSubviews() {
        sileo_layoutSubviews()
        TabBarController.applyFloatingPopupContentInset(to: self)
        TabBarController.updateCapsuleMask(for: self)
    }
}

/// Follows the scroll views the app puts on screen, so a bar floating over a
/// list can step back while the list moves and come back once it stops — the
/// way the chat's composer fades in Luros while the transcript scrolls.
final class SileoScrollWatcher: NSObject {
    static let shared = SileoScrollWatcher()

    /// Called on the main queue with whether a list is moving right now.
    var onChange: ((Bool) -> Void)?
    private(set) var isMoving = false

    private final class Observation {
        weak var scrollView: UIScrollView?
        let tokens: [NSKeyValueObservation]

        init(scrollView: UIScrollView, tokens: [NSKeyValueObservation]) {
            self.scrollView = scrollView
            self.tokens = tokens
        }
    }

    private var observations: [ObjectIdentifier: Observation] = [:]
    private var settle: Timer?
    private var backgroundObserver: NSObjectProtocol?
    private var installed = false

    /// Every scroll view reaches this through `UIView`'s `didMoveToWindow`, so
    /// one exchange covers the whole app without each list being taught about
    /// the bar. Only scroll views are watched; everything else passes through.
    func install() {
        guard !installed else { return }
        installed = true
        guard let original = class_getInstanceMethod(UIView.self, #selector(UIView.didMoveToWindow)),
              let replacement = class_getInstanceMethod(UIView.self, #selector(UIView.sileo_didMoveToWindow)) else {
            return
        }
        method_exchangeImplementations(original, replacement)
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // A fling does not survive the app leaving the screen, and a bar
            // left faded would come back at rest looking wrong.
            self?.rest()
        }
    }

    fileprivate func track(_ scrollView: UIScrollView) {
        let key = ObjectIdentifier(scrollView)
        guard scrollView.window != nil else {
            observations[key] = nil
            scrollView.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            return
        }
        if let entry = observations[key], entry.scrollView === scrollView { return }
        // The drag itself is heard from the scroll view's own pan, and the
        // offset and bounds are watched as well so a list moved another way
        // still counts.
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
        let offset = scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak scrollView] _, _ in
            guard let self = self, let scrollView = scrollView else { return }
            self.moved(scrollView)
        }
        let bounds = scrollView.observe(\.bounds, options: [.new]) { [weak self, weak scrollView] _, _ in
            guard let self = self, let scrollView = scrollView else { return }
            self.moved(scrollView)
        }
        observations[key] = Observation(scrollView: scrollView, tokens: [offset, bounds])
    }

    @objc private func panChanged(_ gesture: UIPanGestureRecognizer) {
        guard let scrollView = gesture.view as? UIScrollView else { return }
        switch gesture.state {
        case .began, .changed:
            moved(scrollView)
        case .ended, .cancelled, .failed:
            // The fling carries on after the finger lifts; the settle timer
            // keeps asking until the list has actually stopped.
            scheduleSettle()
        default:
            break
        }
    }

    /// A drag heard from the bar's own pan, registered on the spot: a list
    /// whose scroll view never announced itself still quiets the bar.
    func began(_ scrollView: UIScrollView) {
        track(scrollView)
        moved(scrollView)
    }

    /// The finger has lifted; a fling may still be going, so the settle timer
    /// decides when the cluster comes back.
    func ended() {
        scheduleSettle()
    }

    private func moved(_ scrollView: UIScrollView) {
        // Layout passes and transforms move bounds too, so only a drag or a
        // fling under the reader's finger counts as the list moving.
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        if !isMoving {
            isMoving = true
            onChange?(true)
        }
        scheduleSettle()
    }

    /// The list never says when a fling has come to rest, so ask again once it
    /// has had a moment to stop; while anything on screen is still moving,
    /// keep asking.
    private func scheduleSettle() {
        settle?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if self.anyMoving() {
                self.scheduleSettle()
            } else {
                self.rest()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        settle = timer
    }

    private func anyMoving() -> Bool {
        for entry in observations.values {
            guard let scrollView = entry.scrollView else { continue }
            if scrollView.isTracking || scrollView.isDecelerating { return true }
        }
        return false
    }

    private func rest() {
        settle?.invalidate()
        settle = nil
        guard isMoving else { return }
        isMoving = false
        onChange?(false)
    }
}

extension UIView {
    /// Exchanged with the view's own `didMoveToWindow`, so a scroll view on its
    /// way on screen starts being watched and one leaving stops.
    @objc func sileo_didMoveToWindow() {
        sileo_didMoveToWindow()
        if let scrollView = self as? UIScrollView {
            SileoScrollWatcher.shared.track(scrollView)
        }
    }
}

