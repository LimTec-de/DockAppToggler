import ApplicationServices

extension AXUIElement {
    /// Reads several attributes with one message. Each message waits for the other app,
    /// which takes 100 ms and more when that app is busy. Missing attributes are left out.
    func values(of attributes: [String]) -> [String: AnyObject] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, attributes as CFArray, [], &result) == .success,
              let values = result as? [AnyObject] else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(attributes, values).filter { !Self.isMissing($0.1) })
    }

    private static func isMissing(_ value: AnyObject) -> Bool {
        value is NSNull || CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetType(value as! AXValue) == .axError
    }
}
