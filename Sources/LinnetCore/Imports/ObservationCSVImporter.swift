import Foundation

public enum ObservationCSVImporter {
    public static func read(_ url: URL) throws -> ObservationImportFile {
        try parse(CSVReader.read(url), filename: url.lastPathComponent, url: url)
    }

    public static func parse(_ data: Data, filename: String = "TEST FIXTURE.csv", url: URL? = nil) throws -> ObservationImportFile {
        var table = try CSVReader.table(data)
        // Read by the header's names when they are eBird's English ones, whatever their order. With any of them missing (in
        // another language, or left out while the rows still have the column) the rows themselves say what they are.
        let known = Set(table.headers.map(CSVReader.normalizeHeader)), layout = EBirdCSVLayout.headers.allSatisfy { known.contains(CSVReader.normalizeHeader($0)) } ? nil : EBirdCSVLayout.fitted(table)
        if case .success(let fitted)? = layout { table = fitted } else { table = try CSVReader.checked(table) }
        let headerSet = Set(table.headers.map(CSVReader.normalizeHeader))
        let format: ObservationCSVFormat
        if headerSet.contains("submissionid"), headerSet.contains("count"), headerSet.contains("date"), headerSet.contains("scientificname") {
            format = .ebirdMyData
        } else if headerSet.contains("id") || headerSet.contains("observationid"),
                  headerSet.contains("observedon"), headerSet.contains("taxonid") || headerSet.contains("userlogin") {
            format = .inaturalist
        } else if headerSet.contains("scientificname"), headerSet.contains("commonname") || headerSet.contains("species") {
            format = .ebirdLifeList
        } else {
            // With most of MyEBirdData's own columns there, what is wrong is the few that are not.
            let missing = ["Submission ID", "Scientific Name", "Count", "Date"].filter { !headerSet.contains(CSVReader.normalizeHeader($0)) }
            if missing.count <= 2 { throw ObservationImportError.missingColumns(missing) }
            if case .failure(let reason)? = layout { throw reason }
            throw ObservationImportError.unknownFormat
        }
        let aliases = format == .inaturalist ? INaturalistCSVAdapter.aliases : EBirdCSVAdapter.aliases
        var mapping: [String: String] = [:]
        for (field, names) in aliases {
            let matches = table.headers.filter { names.map(CSVReader.normalizeHeader).contains(CSVReader.normalizeHeader($0)) }
            guard matches.count <= 1 else { throw ObservationImportError.invalid(L("“\(field)”对应多列，请保留一列后重试。")) }
            mapping[field] = matches.first
        }
        var rows: [CSVObservationRow] = []
        for (offset, record) in table.rows.enumerated() {
            try Task.checkCancellation()
            let padded = record.values + Array(repeating: "", count: max(0, table.headers.count - record.values.count))
            var raw = Dictionary(uniqueKeysWithValues: zip(table.headers, padded))
            if record.values.count > table.headers.count {
                for index in table.headers.count..<record.values.count { raw["__extra_\(index)"] = record.values[index] }
            }
            var row = CSVObservationRow(id: offset + 1, line: record.line, raw: raw)
            do {
                guard record.values.count <= table.headers.count else { throw ObservationImportError.invalid(L("此行的列数多于表头。")) }
                if record.values.count < table.headers.count {
                    row.warnings.append(L("此行缺少末尾 \(table.headers.count - record.values.count) 列，按空白处理。"))
                }
                let values = CSVSourceValues(raw: raw, mapping: mapping)
                switch format {
                case .ebirdMyData: try EBirdCSVAdapter.fill(&row, values)
                case .inaturalist: try INaturalistCSVAdapter.fill(&row, values)
                case .ebirdLifeList: row.issue = ObservationImportError.lifeList.localizedDescription
                }
            } catch { row.issue = error.localizedDescription }
            rows.append(row)
        }
        // A Checklist is one source event; inconsistent shared fields invalidate the entire group.
        let groups = Dictionary(grouping: rows.indices.filter { rows[$0].checklist != nil }) { rows[$0].checklist!.submissionID }
        for indices in groups.values {
            let payloads = Set(indices.compactMap { rows[$0].checklist?.rawPayload })
            if payloads.count > 1 {
                // The columns that differ, as the file names them: what to look for when putting it right.
                let fields = payloads.compactMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
                let differing = table.headers.filter { header in Set(fields.map { $0[header] ?? "" }).count > 1 }
                let issue = differing.isEmpty ? L("同一份清单各行的信息不一致。") : L("同一份清单各行的 \(differing.joined(separator: L("、"))) 不一致。")
                for index in indices { rows[index].issue = issue }
            }
        }
        return ObservationImportFile(url: url, filename: filename, sha256: ImportCanonical.hash(data), format: format,
                                     encoding: table.encoding, headers: table.headers, fieldMapping: mapping, rows: rows)
    }
}

struct CSVSourceValues {
    let raw: [String: String]
    let mapping: [String: String]
    func value(_ field: String) -> String { mapping[field].flatMap { raw[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    func optional(_ field: String) -> String? { let text = value(field); return text.isEmpty ? nil : text }
    func required(_ field: String, _ title: String) throws -> String {
        guard let result = optional(field) else { throw ObservationImportError.invalid(L("缺少\(title)。")) }
        return result
    }
    func payload(_ fields: [String]) throws -> String {
        try ImportCanonical.json(Dictionary(uniqueKeysWithValues: fields.compactMap { field in mapping[field].map { ($0, raw[$0] ?? "") } }))
    }
    func number(_ field: String, _ title: String) throws -> Double? {
        guard let raw = optional(field) else { return nil }
        guard let value = Double(raw), value.isFinite, value >= 0 else { throw ObservationImportError.invalid(L("\(title)必须是非负数字。")) }
        return value
    }
    func integer(_ field: String, _ title: String) throws -> Int64? {
        guard let raw = optional(field) else { return nil }
        guard raw.range(of: "^[0-9]+$", options: .regularExpression) != nil, let value = Int64(raw), value >= 1 else { throw ObservationImportError.invalid(L("\(title)必须是正整数。")) }
        return value
    }
    func location(source: DataSource, precision: CoordinatePrecision = .approximate, withheld: Bool = false) throws -> LocationFields? {
        var fields = LocationFields(name: optional("location") ?? L("未命名地点"))
        fields.source = source; fields.sourceLocationID = optional("locationID")
        if !withheld {
            let latitude = optional("latitude"), longitude = optional("longitude")
            guard (latitude == nil) == (longitude == nil) else { throw ObservationImportError.invalid(L("经纬度必须同时提供或同时留空。")) }
            if let latitude, let longitude {
                guard let lat = Double(latitude), let lon = Double(longitude), lat.isFinite, lon.isFinite,
                      (-90...90).contains(lat), (-180...180).contains(lon) else { throw ObservationImportError.invalid(L("经纬度超出范围或格式错误。")) }
                fields.latitude = lat; fields.longitude = lon; fields.coordinatePrecision = precision
            }
        } else { fields.coordinatePrecision = .withheld }
        fields.accuracyMeters = try number("accuracy", L("坐标不确定性"))
        if fields.accuracyMeters == nil && precision != .obscured && !withheld {
            fields.accuracyMeters = try number("fallbackAccuracy", L("坐标不确定性"))
        }
        if optional("location") == nil && fields.latitude == nil && fields.sourceLocationID == nil && !withheld { return nil }
        try fields.validate(); return fields
    }
}

enum CSVSourceTime {
    static func date(_ text: String, ebird: Bool = false) throws -> String {
        var value = text
        if ebird && text.contains("/") {
            let parts = text.split(separator: "/")
            guard parts.count == 3, let month = Int(parts[0]), let day = Int(parts[1]), let year = Int(parts[2]), parts[2].count == 4 else { throw ObservationImportError.invalid(L("日期须为 yyyy-MM-dd 或 eBird 的 MM/dd/yyyy。")) }
            value = String(format: "%04d-%02d-%02d", year, month, day)
        }
        do { try DataValidation.date(value) } catch { throw ObservationImportError.invalid(L("日期无效或不完整。")) }
        return value
    }
    static func time(_ text: String?) throws -> String? {
        guard let text, !text.isEmpty else { return nil }
        let components = text.uppercased().split(whereSeparator: { $0.isWhitespace })
        let parts = components.first!.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let rawHour = Int(parts[0]), let minute = Int(parts[1]), let second = parts.count == 3 ? Int(parts[2]) : 0,
              (0...59).contains(minute), (0...59).contains(second) else { throw ObservationImportError.invalid(L("时间格式错误。")) }
        var hour = rawHour
        if components.count == 2 {
            guard (1...12).contains(hour), ["AM", "PM"].contains(components[1]) else { throw ObservationImportError.invalid(L("12 小时时间须注明 AM 或 PM。")) }
            hour %= 12; if components[1] == "PM" { hour += 12 }
        } else if components.count != 1 || !(0...23).contains(hour) { throw ObservationImportError.invalid(L("时间超出范围。")) }
        return String(format: "%02d:%02d:%02d", hour, minute, second)
    }
    static func timestamp(_ text: String, observedOn: String) throws -> (String, Int64?) {
        let pattern = "^([0-9]{4}-[0-9]{2}-[0-9]{2})[T ]([0-9]{2}:[0-9]{2}:[0-9]{2})(?:\\.[0-9]+)?(Z|[+-][0-9]{2}:?[0-9]{2})?$"
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { throw ObservationImportError.invalid(L("时间须包含完整的日期和时间。")) }
        func group(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
        guard try date(group(1)!) == observedOn else { throw ObservationImportError.invalid(L("两处日期不一致，请核对文件。")) }
        let clock = try time(group(2))!
        var offset: Int64?
        if let zone = group(3) {
            if zone == "Z" { offset = 0 }
            else {
                let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
                let hours = Int64(digits.prefix(2))!, minutes = Int64(digits.suffix(2))!
                guard minutes < 60, hours <= 14, hours < 14 || minutes == 0 else { throw ObservationImportError.invalid(L("时区偏移超出范围。")) }
                offset = (hours * 60 + minutes) * (zone.first == "-" ? -1 : 1)
            }
        }
        return (clock, offset)
    }
}

enum EBirdCSVAdapter {
    static let aliases = [
        "submissionID": ["Submission ID"], "scientificName": ["Scientific Name"], "commonName": ["Common Name"],
        "taxonID": ["Species Code", "Taxon ID"], "taxonomyVersion": ["Taxonomy Version"], "count": ["Count"],
        "date": ["Date"], "time": ["Time"], "locationID": ["Location ID"], "location": ["Location"],
        "latitude": ["Latitude"], "longitude": ["Longitude"], "protocol": ["Protocol"], "duration": ["Duration (Min)", "Duration Minutes"],
        "observers": ["Number of Observers"], "details": ["Observation Details"], "comments": ["Checklist Comments"],
        "state": ["State/Province"], "county": ["County"], "allReported": ["All Obs Reported"],
        "distance": ["Distance Traveled (km)"], "area": ["Area Covered (ha)"]
    ]
    static func fill(_ row: inout CSVObservationRow, _ values: CSVSourceValues) throws {
        let submission = try values.required("submissionID", "Submission ID")
        let name = try values.required("scientificName", L("学名"))
        let date = try CSVSourceTime.date(values.required("date", L("观察日期")), ebird: true)
        let time = try CSVSourceTime.time(values.optional("time"))
        var fields = ObservationFields(observedOn: date)
        fields.source = .ebird; fields.sourceRecordID = submission
        fields.originalScientificName = name; fields.originalCommonName = values.optional("commonName"); fields.originalTaxonID = values.optional("taxonID")
        // MyEBirdData has no observation-row ID. This is a local fallback key within one account/Checklist,
        // never a claimed eBird ID or a reason to merge internal Taxon records.
        fields.sourceItemKey = fields.originalTaxonID.map { "taxon:v1:" + $0 } ?? "name:v1:" + ImportCanonical.hash(name.precomposedStringWithCanonicalMapping)
        fields.observedTime = time; fields.rawCount = values.optional("count")
        switch values.value("count").uppercased() {
        case "X": fields.count = .unknown
        case "": fields.count = .notRecorded; row.warnings.append(L("未记录数量。"))
        case let count:
            guard count.range(of: "^[0-9]+$", options: .regularExpression) != nil else { throw ObservationImportError.invalid(L("数量须为非负整数、X 或空白。")) }
            guard let number = Int64(count), number <= ObservationLimits.maxCount else {
                throw ObservationImportError.invalid(L("数量超过 \(ObservationLimits.maxCount / 10_000) 万，请核对。"))
            }
            fields.count = .exact(number)
        }
        fields.description = values.value("details"); fields.rawPayload = try ImportCanonical.json(row.raw)
        if submission.range(of: "^S[0-9]+$", options: .regularExpression) != nil { fields.observationURL = "https://ebird.org/checklist/" + submission }
        var checklist = ChecklistFields(sourceAccountID: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, submissionID: submission, observedOn: date)
        checklist.observedTime = time; checklist.protocolName = values.value("protocol")
        checklist.durationMinutes = try values.number("duration", L("观察时长"))
        if let minutes = checklist.durationMinutes, minutes > ObservationLimits.maxDurationMinutes {
            throw ObservationImportError.invalid(L("观察时长超过 \(Int(ObservationLimits.maxDurationMinutes)) 分钟（一天），请核对。"))
        }
        checklist.numberOfObservers = try values.integer("observers", L("观察者人数"))
        checklist.comments = values.value("comments")
        checklist.rawPayload = try values.payload(["submissionID", "date", "time", "locationID", "location", "latitude", "longitude", "protocol", "duration", "observers", "comments", "state", "county", "allReported", "distance", "area"])
        row.observation = fields; row.checklist = checklist; row.location = try values.location(source: .ebird)
        row.taxonomyVersion = values.value("taxonomyVersion")
        if time == nil { row.warnings.append(L("未记录时间。")) }
    }
}

enum INaturalistCSVAdapter {
    static let aliases = [
        "recordID": ["id", "observation_id"], "scientificName": ["scientific_name"], "commonName": ["common_name"], "taxonID": ["taxon_id"],
        "date": ["observed_on"], "timestamp": ["time_observed_at"], "username": ["user_login"], "userID": ["user_id"],
        "location": ["place_guess"], "latitude": ["latitude"], "longitude": ["longitude"], "accuracy": ["public_positional_accuracy"], "fallbackAccuracy": ["positional_accuracy"],
        "geoprivacy": ["geoprivacy"], "taxonGeoprivacy": ["taxon_geoprivacy"], "obscured": ["coordinates_obscured"],
        "quality": ["quality_grade"], "url": ["url", "observation_url"], "description": ["description"]
    ]
    static func fill(_ row: inout CSVObservationRow, _ values: CSVSourceValues) throws {
        let id = try values.required("recordID", "Observation ID")
        guard id.range(of: "^[0-9]+$", options: .regularExpression) != nil, Int64(id).map({ $0 > 0 }) == true else { throw ObservationImportError.invalid(L("记录编号须为正整数。")) }
        let date = try CSVSourceTime.date(values.required("date", "observed_on"))
        var fields = ObservationFields(observedOn: date)
        fields.source = .inaturalist; fields.sourceRecordID = id
        fields.originalScientificName = values.optional("scientificName"); fields.originalCommonName = values.optional("commonName"); fields.originalTaxonID = values.optional("taxonID")
        if let timestamp = values.optional("timestamp") { (fields.observedTime, fields.utcOffsetMinutes) = try CSVSourceTime.timestamp(timestamp, observedOn: date) }
        fields.description = values.value("description"); fields.qualityGrade = values.optional("quality")
        fields.observationURL = values.optional("url") ?? "https://www.inaturalist.org/observations/" + id
        guard let url = URL(string: fields.observationURL!), ["http", "https"].contains(url.scheme), url.host != nil else { throw ObservationImportError.invalid(L("观察网址格式错误。")) }
        fields.rawPayload = try ImportCanonical.json(row.raw)
        let privacy = [values.value("geoprivacy"), values.value("taxonGeoprivacy")].map { $0.lowercased() }
        guard privacy.allSatisfy({ ["", "open", "obscured", "private"].contains($0) }) else { throw ObservationImportError.invalid(L("无法识别坐标的隐私设置。")) }
        let flag = values.value("obscured").lowercased()
        guard ["", "true", "false", "1", "0"].contains(flag) else { throw ObservationImportError.invalid(L("坐标的隐私设置格式错误。")) }
        let obscured = privacy.contains("obscured") || ["true", "1"].contains(flag)
        row.location = try values.location(source: .inaturalist, precision: obscured ? .obscured : .approximate, withheld: privacy.contains("private"))
        row.sourceUsername = values.optional("username"); row.sourceUserID = values.optional("userID")
        row.observation = fields
        if obscured { row.warnings.append(L("坐标经过模糊处理。")) }
        if privacy.contains("private") { row.warnings.append(L("坐标为隐藏状态，未用于定位。")) }
        if fields.originalScientificName == nil { row.warnings.append(L("缺少学名，记为未鉴定。")) }
    }
}
