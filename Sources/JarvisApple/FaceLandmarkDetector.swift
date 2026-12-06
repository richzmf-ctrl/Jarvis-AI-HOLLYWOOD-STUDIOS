#if canImport(Vision)
import Vision
import CoreGraphics
import JarvisCore

public enum FaceLandmarkDetector {
    public enum DetectError: Error, CustomStringConvertible {
        case noFace, incomplete
        public var description: String { self == .noFace ? "No face was found in the portrait." : "The face was found but the lips/eyes could not be located." }
    }

    /// Detects the largest face with Vision and returns landmarks in top-left-origin pixel coordinates of `image`.
    public static func detect(_ image: CGImage) throws -> FaceLandmarks {
        let req = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        guard let face = (req.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { throw DetectError.noFace }
        guard let lm = face.landmarks, let outer = lm.outerLips, let inner = lm.innerLips, let le = lm.leftEye, let re = lm.rightEye else { throw DetectError.incomplete }
        let size = CGSize(width: image.width, height: image.height)
        func pts(_ r: VNFaceLandmarkRegion2D?) -> [Point2] { (r?.pointsInImage(imageSize: size) ?? []).map { Point2(Double($0.x), Double(size.height - $0.y)) } }
        let bb = face.boundingBox
        let box = [Double(bb.minX * size.width), Double((1 - bb.maxY) * size.height), Double(bb.width * size.width), Double(bb.height * size.height)]
        return FaceLandmarks(faceBox: box, outerLips: pts(outer), innerLips: pts(inner), leftEye: pts(le), rightEye: pts(re), faceContour: pts(lm.faceContour),
                             noseTip: pts(lm.nose).max(by: { $0.y < $1.y }))
    }
}
#endif
