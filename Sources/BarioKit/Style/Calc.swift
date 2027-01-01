import Foundation

/// `calc()`, `min()`, `max()` and `clamp()` over whatever a caller makes of the values written in
/// them: a colour's channels, which may not be known until commit, or plain quantities.
struct CalcFunctions<Value> {
    static var names: Set<String> { ["calc", "min", "max", "clamp"] }

    var position: CSSPosition
    var leaf: (CSSComponent) throws -> Value
    /// `+`, `-`, `*` or `/`.
    var operation: (Character, Value, Value) throws -> Value
    var least: ([Value]) throws -> Value
    var most: ([Value]) throws -> Value

    /// What `component` comes to, or nil when it isn't one of these functions.
    func evaluate(_ component: CSSComponent) throws -> Value? {
        guard case .function(let name, let args) = component else { return nil }
        switch name {
        // Parentheses in one of these are a function with no name.
        case "calc", "":
            guard args.count == 1, !args[0].isEmpty else {
                throw CSSError("'\(component.text)' takes one expression, with no commas", at: position)
            }
            return try expression(args[0])
        case "min", "max":
            guard !args.isEmpty, args.allSatisfy({ !$0.isEmpty }) else {
                throw CSSError("\(name)() takes one or more values separated by commas", at: position)
            }
            let terms = try args.map(expression)
            return name == "min" ? try least(terms) : try most(terms)
        case "clamp":
            guard args.count == 3, args.allSatisfy({ !$0.isEmpty }) else {
                throw CSSError("clamp() takes a least, a value and a most, separated by commas", at: position)
            }
            let terms = try args.map(expression)
            // As in CSS: the least wins over the most when they cross.
            return try most([terms[0], least([terms[1], terms[2]])])
        default:
            return nil
        }
    }

    /// `+` and `-` below `*` and `/`, left to right.
    private func expression(_ tokens: [CSSComponent]) throws -> Value {
        var index = 0

        func operand() throws -> Value {
            guard index < tokens.count else {
                throw CSSError("calc(\(tokens.text)) ends with an operator", at: position)
            }
            let token = tokens[index]
            switch token {
            case .delim, .slash:
                throw CSSError("calc(\(tokens.text)) has '\(token.text)' where a value belongs", at: position)
            default:
                index += 1
                return try evaluate(token) ?? leaf(token)
            }
        }

        func product() throws -> Value {
            var value = try operand()
            while index < tokens.count {
                let op: Character
                switch tokens[index] {
                case .delim("*"): op = "*"
                case .slash: op = "/"
                default: return value
                }
                index += 1
                value = try operation(op, value, try operand())
            }
            return value
        }

        var value = try product()
        while index < tokens.count, case .delim(let op) = tokens[index], op == "+" || op == "-" {
            index += 1
            value = try operation(op, value, try product())
        }
        guard index == tokens.count else {
            throw CSSError("calc(\(tokens.text)) needs an operator before '\(tokens[index].text)'; "
                           + "+ and - need a space on each side", at: position)
        }
        return value
    }
}

/// A plain number, or one of something: points, seconds, degrees or percent.
private struct Quantity {
    var value: Double
    var unit: String?
    /// How it was written, for error messages.
    var text: String

    init(_ value: Double, _ unit: String?, text: String? = nil) {
        self.value = value
        self.unit = unit
        self.text = text ?? CSSComponent.number(value, unit: unit).text
    }

    /// Units of the same thing become one, so they add up.
    init(_ component: CSSComponent, at position: CSSPosition) throws {
        guard case .number(let value, let unit) = component else {
            throw CSSError("calc() works on numbers, and '\(component.text)' isn't one", at: position)
        }
        switch unit {
        case "px": self.init(value, "pt", text: component.text)
        case "ms": self.init(value / 1000, "s", text: component.text)
        case "turn": self.init(value * 360, "deg", text: component.text)
        default: self.init(value, unit)
        }
    }

    static func functions(at position: CSSPosition) -> CalcFunctions<Quantity> {
        func alike(_ terms: [Quantity]) throws -> String? {
            if let other = terms.first(where: { $0.unit != terms[0].unit }) {
                throw CSSError("'\(terms[0].text)' and '\(other.text)' are in different "
                               + "units, so they can't be added or compared", at: position)
            }
            return terms[0].unit
        }
        return CalcFunctions(
            position: position,
            leaf: { try Quantity($0, at: position) },
            operation: { op, a, b in
                switch op {
                case "+": return Quantity(a.value + b.value, try alike([a, b]))
                case "-": return Quantity(a.value - b.value, try alike([a, b]))
                case "*":
                    guard a.unit == nil || b.unit == nil else {
                        throw CSSError("'\(a.text)' times '\(b.text)': one side of * "
                                       + "is a plain number", at: position)
                    }
                    return Quantity(a.value * b.value, a.unit ?? b.unit)
                default:
                    guard b.unit == nil, b.value != 0 else {
                        throw CSSError("'\(a.text)' over '\(b.text)': / divides by a plain "
                                       + "number, and not by 0", at: position)
                    }
                    return Quantity(a.value / b.value, a.unit)
                }
            },
            least: { Quantity($0.map(\.value).min() ?? 0, try alike($0)) },
            most: { Quantity($0.map(\.value).max() ?? 0, try alike($0)) })
    }
}

extension Array where Element == CSSComponent {
    /// Each `calc()` and its kin worked out to the number it is, so no property's parser has to
    /// know of them. Not in a colour's channels, where a percentage or a name is the channel's.
    func calculated(at position: CSSPosition) throws -> [CSSComponent] {
        guard mentions(CalcFunctions<Quantity>.names) else { return self }
        let functions = Quantity.functions(at: position)
        return try map { component in
            guard case .function(let name, let args) = component, !CSSValue.channelFunctions.contains(name) else {
                return component
            }
            if CalcFunctions<Quantity>.names.contains(name), let quantity = try functions.evaluate(component) {
                return .number(quantity.value, unit: quantity.unit)
            }
            return .function(name, try args.map { try $0.calculated(at: position) })
        }
    }
}
