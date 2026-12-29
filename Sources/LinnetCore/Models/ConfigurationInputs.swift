import Foundation

public struct PersonInput: Sendable {
    public var displayName: String
    public var photographerCode: String
    public var isActive: Bool
    public init(displayName: String = "", photographerCode: String = "", isActive: Bool = true) {
        self.displayName = displayName; self.photographerCode = photographerCode; self.isActive = isActive
    }
    public init(_ person: Person) { self.init(displayName: person.displayName, photographerCode: person.photographerCode, isActive: person.isActive) }
}

public struct CameraDeviceInput: Sendable {
    public var displayName: String
    public var manufacturer: String
    public var model: String
    public var code: String
    public var isActive: Bool
    public init(displayName: String = "", manufacturer: String = "", model: String = "", code: String = "", isActive: Bool = true) {
        self.displayName = displayName; self.manufacturer = manufacturer; self.model = model; self.code = code; self.isActive = isActive
    }
    public init(_ device: CameraDevice) {
        self.init(displayName: device.displayName, manufacturer: device.manufacturer, model: device.model, code: device.code, isActive: device.isActive)
    }
}

public struct CameraAliasInput: Sendable {
    public var cameraDeviceID: UUID
    public var rawMake: String
    public var rawModel: String
    public init(cameraDeviceID: UUID, rawMake: String = "", rawModel: String = "") {
        self.cameraDeviceID = cameraDeviceID; self.rawMake = rawMake; self.rawModel = rawModel
    }
    public init(_ alias: CameraAlias) { self.init(cameraDeviceID: alias.cameraDeviceID, rawMake: alias.rawMake, rawModel: alias.rawModel) }
}
