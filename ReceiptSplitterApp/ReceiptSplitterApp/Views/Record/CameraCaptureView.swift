import SwiftUI
import UIKit

struct CameraCaptureView: UIViewControllerRepresentable {
    let onImageCaptured: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        picker.cameraOverlayView = Self.makeGuidanceOverlay(in: picker.view.bounds)
        return picker
    }

    /// 取景提示。
    ///
    /// 淡墨热敏票读不准的根子是**每个字符落到多少像素上**，而那主要由构图决定：
    /// 2026-09-08 实测的那张票只占画面三分之一宽，等于先把分辨率打了三折——
    /// 每字符 20px，15 个金额只读对 5 个。同一张票填满画面能到 100px 以上。
    /// 这是任何后处理都换不来的增益，而用户一抬手就能做到，所以在这里说。
    ///
    /// 关掉交互，让点击穿透到系统自带的快门和取消按钮上——我们只是贴一张纸条，
    /// 不接管相机 UI。
    private static func makeGuidanceOverlay(in bounds: CGRect) -> UIView {
        let overlay = UIView(frame: bounds)
        overlay.backgroundColor = .clear
        overlay.isUserInteractionEnabled = false

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        card.layer.cornerRadius = 14

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.text = "展平小票，让它填满取景框\n太长就分段拍，每段留一点重叠"

        card.addSubview(label)
        overlay.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            card.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 16),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -24),
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        ])
        return overlay
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let parent: CameraCaptureView

        init(parent: CameraCaptureView) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImageCaptured(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
