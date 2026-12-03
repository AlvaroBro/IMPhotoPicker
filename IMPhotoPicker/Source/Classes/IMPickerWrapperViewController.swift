//
//  IMPickerWrapperViewController.swift
//  IMPhotoPicker
//
//  Created by Alvaro Marcos on 9/2/25.
//

import UIKit
import Photos

// MARK: - IMPickerWrapperViewControllerDelegate
@objc public protocol IMPickerWrapperViewControllerDelegate: IMPickerViewControllerDelegate {
    /// Called when the send button is tapped.
    func pickerWrapperViewController(_ controller: IMPickerWrapperViewController, didTapSendWithText text: String, selection: [PHAsset], hdModeEnabled: Bool)

    @objc optional func pickerWrapperViewController(_ controller: IMPickerWrapperViewController, didTapEditWithText text: String, selection: [PHAsset], hdModeEnabled: Bool)
}

// MARK: - IMPickerWrapperViewController
@objcMembers public class IMPickerWrapperViewController: UIViewController {

    // MARK: - Public Properties
    ///
    public var configuration: IMPickerConfiguration = IMPickerConfiguration() {
        didSet {
            pickerViewController.configuration = configuration
            inputBar.applyConfiguration(configuration.inputBarConfiguration)
        }
    }
    
    /// Delegate for container events.
    public weak var delegate: IMPickerWrapperViewControllerDelegate?

    public var allowsEditing: Bool = false {
        didSet { inputBar.showsEditButton = allowsEditing }
    }
    
    /// The internally instantiated picker.
    public let pickerViewController: IMPickerViewController
    
    /// The input bar view.
    public let inputBar: IMInputBarView = {
        let view = IMInputBarView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    // MARK: - Private Properties
    private let childNavigationController: UINavigationController
    private var selectedAssetCount: Int = 0
    private var shouldRestoreTextFocus = false
    private let inputBarBackdrop = UIView()
    private var editThumbnailRequests: [PHImageRequestID] = []

    // MARK: - Initializers
    public init() {
        pickerViewController = IMPickerViewController()
        pickerViewController.configuration = IMPickerConfiguration()
        pickerViewController.configuration.rightButtonStyle = .hdModeToggle
        childNavigationController = UINavigationController(rootViewController: pickerViewController)
        super.init(nibName: nil, bundle: nil)
        pickerViewController.delegate = self
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(textDidBeginEditing),
                                               name: UITextView.textDidBeginEditingNotification,
                                               object: inputBar.textView)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        addChild(childNavigationController)
        childNavigationController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(childNavigationController.view)
        childNavigationController.didMove(toParent: self)
        
        NSLayoutConstraint.activate([
            childNavigationController.view.topAnchor.constraint(equalTo: view.topAnchor),
            childNavigationController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            childNavigationController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            childNavigationController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        setupInputBar()
        inputBar.sendButton.addTarget(self, action: #selector(sendButtonTapped), for: .touchUpInside)
        inputBar.editButton.addTarget(self, action: #selector(editButtonTapped), for: .touchUpInside)
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationController?.presentedView?.gestureRecognizers?
            .compactMap { $0 as? UIPanGestureRecognizer }
            .forEach { $0.addTarget(self, action: #selector(sheetDragged(_:))) }
    }

    override open func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        
        let bottomInset = selectedAssetCount > 0 ? view.bounds.maxY - inputBar.frame.minY : view.safeAreaInsets.bottom
        if pickerViewController.contentInsetBottom != bottomInset {
            pickerViewController.contentInsetBottom = bottomInset
        }
    }

    // MARK: - Public Methods
    public func restoreInputBar() {
        guard shouldRestoreTextFocus else { return }
        shouldRestoreTextFocus = false
        inputBar.textView.becomeFirstResponder()
    }

    public func prepareForInputBarDismissal() {
        shouldRestoreTextFocus = shouldRestoreTextFocus || inputBar.isFirstResponder
        _ = inputBar.resignFirstResponder()
    }

    // MARK: - Private Methods
    private func setupInputBar() {
        let keyboardOverlap: CGFloat = 200
        inputBarBackdrop.backgroundColor = inputBar.backgroundColor
        inputBarBackdrop.isUserInteractionEnabled = false
        inputBarBackdrop.translatesAutoresizingMaskIntoConstraints = false
        [inputBarBackdrop, inputBar].forEach {
            $0.alpha = 0
            view.addSubview($0)
        }
        let backdropBottom = inputBarBackdrop.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: keyboardOverlap)
        backdropBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            inputBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            inputBarBackdrop.topAnchor.constraint(equalTo: inputBar.topAnchor),
            inputBarBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inputBarBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inputBarBackdrop.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor),
            backdropBottom
        ])
    }

    private func updateInputBarVisibility(selectedAssetCount: Int) {
        let wasVisible = self.selectedAssetCount > 0
        let isVisible = selectedAssetCount > 0
        self.selectedAssetCount = selectedAssetCount
        guard isVisible != wasVisible else { return }
        slideInputBar(visible: isVisible)
        if !isVisible {
            _ = inputBar.resignFirstResponder()
        }
        view.setNeedsLayout()
    }

    private func slideInputBar(visible: Bool) {
        let animationKey = "slide"
        let keyPath = "transform.translation.y"
        let views = [inputBarBackdrop, inputBar]
        let hiddenOffset = view.bounds.maxY - inputBar.frame.minY
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, !visible, self.selectedAssetCount == 0 else { return }
            views.forEach {
                $0.alpha = 0
                $0.layer.removeAnimation(forKey: animationKey)
            }
        }
        views.forEach {
            let isSliding = $0.layer.animation(forKey: animationKey) != nil
            let currentOffset = isSliding ? $0.layer.presentation()?.value(forKeyPath: keyPath) : nil
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = currentOffset ?? (visible ? hiddenOffset : 0)
            animation.toValue = visible ? 0 : hiddenOffset
            animation.duration = 0.15
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = visible
            $0.alpha = 1
            $0.layer.add(animation, forKey: animationKey)
        }
        CATransaction.commit()
    }

    @objc private func sheetDragged(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed,
              recognizer.velocity(in: view.window).y > 0,
              inputBar.isFirstResponder else { return }
        _ = inputBar.resignFirstResponder()
    }

    @objc private func textDidBeginEditing() {
        switchToLargeDetentIfNeeded()
    }
    
    @objc private func editButtonTapped() {
        delegate?.pickerWrapperViewController?(self, didTapEditWithText: inputBar.textView.text ?? "", selection: pickerViewController.assets, hdModeEnabled: pickerViewController.isHDModeEnabled)
    }

    private func updateEditThumbnails(selection: [PHAsset]) {
        guard allowsEditing else { return }
        editThumbnailRequests.forEach { PHImageManager.default().cancelImageRequest($0) }
        editThumbnailRequests.removeAll()
        let count = selection.count
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        let size = CGSize(width: 120, height: 120)
        var front: UIImage?
        var back: UIImage?
        inputBar.editButton.setThumbnails(front: nil, back: nil, count: count)
        for (index, asset) in selection.prefix(2).enumerated() {
            let id = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { [weak self] image, _ in
                if index == 0 { front = image } else { back = image }
                self?.inputBar.editButton.setThumbnails(front: front, back: back, count: count)
            }
            editThumbnailRequests.append(id)
        }
    }

    @objc private func sendButtonTapped() {
        delegate?.pickerWrapperViewController(self, didTapSendWithText: inputBar.textView.text ?? "", selection: pickerViewController.assets, hdModeEnabled: pickerViewController.isHDModeEnabled)
    }
    
    private func switchToLargeDetentIfNeeded() {
        if #available(iOS 15.0, *) {
            if let sheet = sheetPresentationController, sheet.selectedDetentIdentifier != .large {
                sheet.animateChanges {
                    sheet.selectedDetentIdentifier = .large
                }
            }
        }
    }
}

// MARK: - IMPickerViewControllerDelegate
extension IMPickerWrapperViewController: IMPickerViewControllerDelegate {

    public func pickerViewController(_ controller: IMPickerViewController, didUpdateSelection selection: [PHAsset], hdModeEnabled: Bool) {
        self.inputBar.badgeCount = selection.count
        updateEditThumbnails(selection: selection)
        delegate?.pickerViewController(controller,
            didUpdateSelection: selection,
            hdModeEnabled: hdModeEnabled
        )
        updateInputBarVisibility(selectedAssetCount: selection.count)
    }

    public func pickerViewController(_ controller: IMPickerViewController, didFinishPicking selection: [PHAsset], hdModeEnabled: Bool) {
        delegate?.pickerViewController(controller,
            didFinishPicking: selection,
            hdModeEnabled: hdModeEnabled
        )
    }

    public func pickerViewControllerDidCancel(_ controller: IMPickerViewController) {
        delegate?.pickerViewControllerDidCancel(controller)
    }

    public func pickerViewControllerDidTapRightButton(_ controller: IMPickerViewController) {
        delegate?.pickerViewControllerDidTapRightButton(controller)
    }
    
    public func pickerViewController(_ controller: IMPickerViewController, didFailWithPermissionError error: Error) {
        delegate?.pickerViewController(controller, didFailWithPermissionError: error)
    }
    
    public func pickerViewControllerDidAttemptToDismiss(_ controller: IMPickerViewController) {
        delegate?.pickerViewControllerDidAttemptToDismiss(controller)
    }
}

// MARK: - UISheetPresentationControllerDelegate Implementation
@available(iOS 15.0, *)
extension IMPickerWrapperViewController: UISheetPresentationControllerDelegate {
    public func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheetPresentationController: UISheetPresentationController) {
        if let detent = sheetPresentationController.selectedDetentIdentifier {
            if detent.rawValue == "custom.detent" {
                _ = inputBar.resignFirstResponder()
            }
        }
    }
}

// MARK: - UIAdaptivePresentationControllerDelegate Implementation
extension IMPickerWrapperViewController : UIAdaptivePresentationControllerDelegate {
    public func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        delegate?.pickerViewControllerDidAttemptToDismiss(pickerViewController)
    }
}
