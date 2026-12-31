import Foundation

struct ReplyChallenge {
    enum Outcome: Equatable { case waiting, accepted, expired, locked }
    let recipient: String
    let baseline: Int64
    let started: Date
    let isTest: Bool
    let phrase: String
    private let clockStart = ContinuousClock.now
    private var attempts = Set<Int64>()
    private(set) var outcome = Outcome.waiting

    init(recipient: String, baseline: Int64, isTest: Bool, started: Date = Date()) {
        self.recipient = recipient
        self.baseline = baseline
        self.isTest = isTest
        self.started = started
        var generator = SystemRandomNumberGenerator()
        var words = [String]()
        while words.count < 4 {
            let next = Self.vocabulary.randomElement(using: &generator)!
            if !words.contains(next) { words.append(next) }
        }
        phrase = words.joined(separator: " ")
    }

    private var minutes: Int { isTest ? 2 : 10 }

    var instructions: String {
        let action = isTest ? "test replies" : "disarm if safe"
        return "\nTo \(action), send only these four words in this chat within \(minutes) minutes.\n\(phrase)"
    }

    // Re-read the short window on each poll because sync can populate message
    // text after the row arrives. Never charge the same row twice.
    mutating func evaluate(_ replies: [ReplyInbox.Reply], now: Date = Date()) -> Outcome {
        guard outcome == .waiting else { return outcome }
        let seconds = minutes * 60
        guard (0..<Double(seconds)).contains(now.timeIntervalSince(started)),
              clockStart.duration(to: .now) < .seconds(seconds) else {
            outcome = .expired
            return outcome
        }
        for reply in replies where reply.id > baseline {
            let body = reply.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = (body.last == "." ? body.dropLast() : body[...]).split(whereSeparator: \.isWhitespace)
            guard words.count == 4, attempts.insert(reply.id).inserted else { continue }
            if words.joined(separator: " ").lowercased() == phrase {
                outcome = .accepted
                break
            }
            if attempts.count >= 5 {
                outcome = .locked
                break
            }
        }
        return outcome
    }

    static let vocabulary = """
        acorn amber anchor apple apron arch arrow atlas autumn avocado
        bacon badge bagel bamboo banana barrel basil basket beach bean
        bear bell berry bike bird blanket bloom blue boat book boots bottle
        bowl box bread brick bridge broom brush bubble butter button
        cabin cactus cake candle candy canoe carrot castle cat cedar chair
        cherry chess chili chip cinnamon circle clay cliff clock cloud clover
        coast cocoa coffee coin comet cookie coral corn cotton crane crown
        dance dawn deer desk dice dock dog dolphin door dragon drum duck
        eagle earth echo egg elbow elm ember engine
        feather fern field fire fish flame flower flute fog forest fork fox
        frog frost fruit garden gate giant glass globe gold goose grape green
        guitar hammer hat hawk heart hill honey horse house ice island
        jacket jade jam jelly jet kite kitten kiwi lake lamp leaf lemon light
        lime lion lotus lunch magic mango maple marble meadow melon milk mint
        mirror moon moss mouse mug music night north nut oak ocean olive orange
        otter owl palm panda paper park peach pear pebble pencil pepper piano
        pie pine pink pizza planet plum pocket pond pony poppy potato pumpkin
        purple rabbit rain rainbow raven red ribbon river rock rose ruby
        sail salad salt sand scarf sea seed shadow shark shell ship shoe silver
        sky snow soap sock song south space spoon spring square star stone
        storm sun sunset table tea tiger toast tomato tower train tree tulip
        turtle valley violet water wave whale wheat wheel wind winter wolf wood
        yellow zebra alpine artist attic bakery balloon barn bat beaver beet
        bench birch biscuit black blade border breeze brook brown bucket camel
        camera canyon carpet cave cheese copper cupcake dairy daisy
        desert diamond dish dream dusk east farm fence flag flash foam fountain
        garlic ghost ginger glove grass gray harbor hazel helmet hotel ink iris
        jar jungle key king ladder lantern lily mail market mountain
        nest noodle pearl polar puzzle quilt radar rocket roof
        rope salmon shield snail sparkle speed spider summer swing tent trail
        velvet wagon walnut west willow window wing yarn
        """.split(whereSeparator: \.isWhitespace).map(String.init)
}
