// Optional macOS helper used by server.js to turn photos upright (Apple Vision, on-device):
//   orient/orient in.jpg out.jpg   → writes the upright photo to out.jpg, prints "<degrees> <scores>"
import Foundation
import ImageIO

let args = CommandLine.arguments
guard args.count >= 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write("usage: orient in.jpg out.jpg\n".data(using: .utf8)!)
    exit(2)
}
let result = Uprighter.upright(image)
guard let data = Uprighter.jpeg(result.image) else { exit(1) }
do { try data.write(to: URL(fileURLWithPath: args[2])) } catch { exit(1) }
let scores = result.scores.sorted { $0.key < $1.key }.map { "\($0.key):\(Int($0.value))" }.joined(separator: " ")
print("\(result.degrees) \(scores)")
