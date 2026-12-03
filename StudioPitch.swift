import Foundation

enum StudioPitchMode: String, Codable, CaseIterable {
    case reference, chromatic, major, minor
    static let names = ["C","D♭","D","E♭","E","F","G♭","G","A♭","A","B♭","B"]
    var label: String {
        switch self { case .reference: return "参考原唱 / 保守"; case .chromatic: return "十二音"; case .major: return "大调"; case .minor: return "自然小调" }
    }
    func shift(center: Float, root: Int, count: Int, spread: Float) -> Float {
        guard self != .reference, count >= 7, spread < 0.55, center.isFinite, (0...130).contains(center) else { return 0 }
        let steps: Set<Int>
        switch self {
        case .major: steps=[0,2,4,5,7,9,11]
        case .minor: steps=[0,2,3,5,7,8,10]
        default: steps=Set(0..<12)
        }
        let mid=Int(center.rounded())
        let allowed=(mid-2...mid+2).filter { steps.contains((($0-root)%12+12)%12) }
        guard let target=allowed.min(by:{abs(Float($0)-center)<abs(Float($1)-center)}) else {return 0}
        let delta=Float(target)-center
        return abs(delta)>0.065 ? min(1.10,max(-1.10,delta)) : 0
    }
}
