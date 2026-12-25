import Foundation

/// Additive V2 migration. V1 configuration tables and UUIDs are never rewritten.
enum CoreSchema {
    private static let metadata = """
        id TEXT PRIMARY KEY NOT NULL CHECK (length(id) = 36),
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
        origin_device_id TEXT NOT NULL CHECK (length(origin_device_id) = 36),
        deleted_at TEXT
        """

    private static func table(_ name: String, _ columns: String) -> String {
        "CREATE TABLE \(name) (\(metadata), \(columns));\n"
    }

    static let versionTwo: String = {
        var sql = table("source_accounts", """
            person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
            source TEXT NOT NULL CHECK (source IN ('ebird', 'inaturalist')),
            username TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(username)) > 0),
            external_user_id TEXT, is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
            UNIQUE(source, username), UNIQUE(id, source)
            """)
        sql += "CREATE UNIQUE INDEX source_account_external_idx ON source_accounts(source, external_user_id) WHERE external_user_id IS NOT NULL AND deleted_at IS NULL;\n"
        sql += table("taxa", """
            scientific_name TEXT NOT NULL CHECK (length(trim(scientific_name)) > 0),
            chinese_name TEXT, japanese_name TEXT, english_name TEXT,
            kingdom TEXT, phylum TEXT, class_name TEXT, order_name TEXT, family TEXT, genus TEXT, species_epithet TEXT,
            rank TEXT NOT NULL CHECK (rank IN ('kingdom','phylum','class','order','family','genus','species','subspecies','unknown')),
            classification_source TEXT NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('accepted','synonym','unresolved'))
            """)
        // Scientific names deliberately have no UNIQUE constraint: names alone are not identity.
        sql += "CREATE INDEX taxa_scientific_name_idx ON taxa(scientific_name);\n"
        sql += table("taxon_names", """
            taxon_id TEXT NOT NULL REFERENCES taxa(id) ON DELETE RESTRICT,
            name TEXT NOT NULL CHECK (length(trim(name)) > 0), language TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('common','scientific','synonym')), source TEXT NOT NULL,
            UNIQUE(taxon_id, name, language, kind, source)
            """)
        sql += table("taxon_source_mappings", """
            source TEXT NOT NULL CHECK (source IN ('ebird','inaturalist')),
            source_taxon_id TEXT, taxonomy_version TEXT NOT NULL DEFAULT '',
            original_scientific_name TEXT NOT NULL, original_common_name TEXT,
            taxon_id TEXT REFERENCES taxa(id) ON DELETE RESTRICT,
            status TEXT NOT NULL CHECK (status IN ('pending','confirmed','rejected')),
            CHECK (status != 'confirmed' OR taxon_id IS NOT NULL)
            """)
        sql += "CREATE UNIQUE INDEX taxon_mapping_identity_idx ON taxon_source_mappings(source,source_taxon_id,taxonomy_version) WHERE source_taxon_id IS NOT NULL AND deleted_at IS NULL;\n"
        sql += table("locations", """
            name TEXT NOT NULL CHECK (length(trim(name)) > 0),
            latitude REAL CHECK (latitude BETWEEN -90 AND 90), longitude REAL CHECK (longitude BETWEEN -180 AND 180),
            accuracy_meters REAL CHECK (accuracy_meters >= 0),
            coordinate_precision TEXT NOT NULL CHECK (coordinate_precision IN ('precise','approximate','obscured','withheld','unknown')),
            source TEXT NOT NULL CHECK (source IN ('manual','ebird','inaturalist')), source_location_id TEXT,
            CHECK ((latitude IS NULL) = (longitude IS NULL)),
            CHECK (coordinate_precision != 'withheld' OR latitude IS NULL),
            CHECK (latitude IS NOT NULL OR coordinate_precision IN ('withheld','unknown'))
            """)
        sql += table("field_sessions", """
            activity_date TEXT NOT NULL, start_time TEXT, end_time TEXT,
            utc_offset_minutes INTEGER CHECK (utc_offset_minutes BETWEEN -840 AND 840),
            location_id TEXT REFERENCES locations(id) ON DELETE RESTRICT, notes TEXT NOT NULL DEFAULT ''
            """)
        sql += table("session_participants", """
            session_id TEXT NOT NULL REFERENCES field_sessions(id) ON DELETE RESTRICT,
            person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE RESTRICT, UNIQUE(session_id,person_id)
            """)
        sql += table("checklists", """
            source_account_id TEXT NOT NULL, source TEXT NOT NULL DEFAULT 'ebird' CHECK (source = 'ebird'),
            submission_id TEXT NOT NULL CHECK (length(trim(submission_id)) > 0),
            session_id TEXT REFERENCES field_sessions(id) ON DELETE RESTRICT,
            location_id TEXT REFERENCES locations(id) ON DELETE RESTRICT,
            observed_on TEXT NOT NULL, observed_time TEXT,
            utc_offset_minutes INTEGER CHECK (utc_offset_minutes BETWEEN -840 AND 840),
            protocol TEXT NOT NULL DEFAULT '', duration_minutes REAL CHECK (duration_minutes >= 0),
            number_of_observers INTEGER CHECK (number_of_observers >= 1),
            comments TEXT NOT NULL DEFAULT '', raw_payload TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(raw_payload)),
            UNIQUE(source_account_id,submission_id), UNIQUE(id,source_account_id,source,submission_id),
            FOREIGN KEY(source_account_id,source) REFERENCES source_accounts(id,source) ON DELETE RESTRICT
            """)
        sql += table("observations", """
            source TEXT NOT NULL CHECK (source IN ('manual','ebird','inaturalist')),
            source_account_id TEXT, source_record_id TEXT, source_item_key TEXT NOT NULL DEFAULT '',
            checklist_id TEXT, session_id TEXT REFERENCES field_sessions(id) ON DELETE RESTRICT,
            taxon_id TEXT REFERENCES taxa(id) ON DELETE RESTRICT,
            identification_status TEXT NOT NULL CHECK (identification_status IN ('unidentified','candidate','confirmed')),
            original_scientific_name TEXT, original_common_name TEXT, original_taxon_id TEXT,
            observed_on TEXT NOT NULL, observed_time TEXT,
            utc_offset_minutes INTEGER CHECK (utc_offset_minutes BETWEEN -840 AND 840),
            location_id TEXT REFERENCES locations(id) ON DELETE RESTRICT,
            count_kind TEXT NOT NULL CHECK (count_kind IN ('exact','unknown','not_recorded')),
            count_value INTEGER CHECK (count_value >= 0), raw_count TEXT,
            quality_grade TEXT, observation_url TEXT, description TEXT NOT NULL DEFAULT '',
            raw_payload TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(raw_payload)),
            CHECK ((count_kind = 'exact' AND count_value IS NOT NULL) OR (count_kind != 'exact' AND count_value IS NULL)),
            CHECK (raw_count IS NULL OR upper(trim(raw_count)) != 'X' OR count_kind = 'unknown'),
            CHECK (identification_status != 'confirmed' OR taxon_id IS NOT NULL),
            CHECK ((source = 'manual' AND source_account_id IS NULL AND source_record_id IS NULL AND checklist_id IS NULL)
                OR (source != 'manual' AND source_account_id IS NOT NULL AND source_record_id IS NOT NULL AND length(trim(source_record_id)) > 0)),
            CHECK ((source = 'ebird' AND checklist_id IS NOT NULL AND length(source_item_key) > 0) OR (source != 'ebird' AND checklist_id IS NULL)),
            FOREIGN KEY(source_account_id,source) REFERENCES source_accounts(id,source) ON DELETE RESTRICT,
            FOREIGN KEY(checklist_id,source_account_id,source,source_record_id) REFERENCES checklists(id,source_account_id,source,submission_id) ON DELETE RESTRICT
            """)
        sql += """
            CREATE UNIQUE INDEX observation_source_identity_idx ON observations(source_account_id,source,source_record_id,source_item_key) WHERE source_record_id IS NOT NULL AND deleted_at IS NULL;
            CREATE INDEX observations_date_idx ON observations(observed_on);
            CREATE INDEX observations_taxon_idx ON observations(taxon_id);
            CREATE INDEX observations_checklist_idx ON observations(checklist_id);
            """
        sql += table("observation_observers", """
            observation_id TEXT NOT NULL REFERENCES observations(id) ON DELETE RESTRICT,
            person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE RESTRICT, UNIQUE(observation_id,person_id)
            """)
        sql += "CREATE INDEX observer_person_idx ON observation_observers(person_id,observation_id);\n"
        sql += table("photos", """
            media_role TEXT NOT NULL CHECK (media_role IN ('personal','external_reference')),
            file_state TEXT NOT NULL DEFAULT 'pending' CHECK (file_state IN ('pending','ready','missing')),
            original_filename TEXT NOT NULL, stored_filename TEXT NOT NULL,
            relative_path TEXT NOT NULL UNIQUE CHECK (relative_path GLOB 'Photos/*' AND instr('/'||relative_path||'/','/../') = 0),
            sha256 TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
            photographer_person_id TEXT REFERENCES persons(id) ON DELETE RESTRICT,
            camera_device_id TEXT REFERENCES camera_devices(id) ON DELETE RESTRICT,
            location_id TEXT REFERENCES locations(id) ON DELETE RESTRICT,
            original_exif_datetime TEXT, capture_local TEXT, utc_offset_minutes INTEGER CHECK (utc_offset_minutes BETWEEN -840 AND 840),
            subsecond TEXT, corrected_capture_local TEXT, corrected_offset_minutes INTEGER CHECK (corrected_offset_minutes BETWEEN -840 AND 840),
            pixel_width INTEGER CHECK (pixel_width > 0), pixel_height INTEGER CHECK (pixel_height > 0),
            file_size INTEGER CHECK (file_size >= 0), exif_json TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(exif_json)),
            rating INTEGER CHECK (rating BETWEEN 1 AND 5), is_featured INTEGER NOT NULL DEFAULT 0 CHECK (is_featured IN (0,1)),
            is_personal_representative INTEGER NOT NULL DEFAULT 0 CHECK (is_personal_representative IN (0,1)),
            title TEXT NOT NULL DEFAULT '', description TEXT NOT NULL DEFAULT '',
            identification_status TEXT NOT NULL DEFAULT 'unidentified' CHECK (identification_status IN ('unidentified','candidate','confirmed')),
            visibility TEXT NOT NULL DEFAULT 'private' CHECK (visibility IN ('private','public_candidate')),
            external_author TEXT, external_source_url TEXT, external_license TEXT, external_license_url TEXT,
            CHECK ((media_role = 'personal' AND photographer_person_id IS NOT NULL)
                OR (media_role = 'external_reference' AND photographer_person_id IS NULL AND is_personal_representative = 0
                    AND external_author IS NOT NULL AND external_source_url IS NOT NULL
                    AND external_license IS NOT NULL AND external_license_url IS NOT NULL
                    AND length(trim(external_author)) > 0 AND length(trim(external_source_url)) > 0
                    AND length(trim(external_license)) > 0 AND length(trim(external_license_url)) > 0))
            """)
        sql += "CREATE UNIQUE INDEX photo_hash_idx ON photos(sha256) WHERE deleted_at IS NULL;\n"
        sql += table("photo_taxa", """
            photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE RESTRICT,
            taxon_id TEXT NOT NULL REFERENCES taxa(id) ON DELETE RESTRICT,
            status TEXT NOT NULL CHECK (status IN ('candidate','confirmed')),
            is_representative INTEGER NOT NULL DEFAULT 0 CHECK (is_representative IN (0,1)),
            CHECK (is_representative = 0 OR status = 'confirmed'), UNIQUE(photo_id,taxon_id)
            """)
        sql += "CREATE UNIQUE INDEX taxon_representative_idx ON photo_taxa(taxon_id) WHERE is_representative = 1 AND deleted_at IS NULL;\n"
        sql += table("photo_observations", """
            photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE RESTRICT,
            observation_id TEXT NOT NULL REFERENCES observations(id) ON DELETE RESTRICT, UNIQUE(photo_id,observation_id)
            """)
        sql += table("photo_sessions", """
            photo_id TEXT NOT NULL REFERENCES photos(id) ON DELETE RESTRICT,
            session_id TEXT NOT NULL REFERENCES field_sessions(id) ON DELETE RESTRICT, UNIQUE(photo_id,session_id)
            """)
        // Reference illustrations cannot become evidence for someone's observation/session.
        for (tableName, _) in [("photo_observations", "observation_id"), ("photo_sessions", "session_id")] {
            for action in ["INSERT", "UPDATE"] {
                sql += """
                    CREATE TRIGGER \(tableName)_personal_\(action.lowercased()) BEFORE \(action) ON \(tableName)
                    WHEN (SELECT media_role FROM photos WHERE id = NEW.photo_id) != 'personal'
                    BEGIN SELECT RAISE(ABORT, 'External reference cannot be personal observation evidence'); END;
                    """
            }
        }
        sql += """
            CREATE TRIGGER photos_reference_role BEFORE UPDATE OF media_role ON photos
            WHEN NEW.media_role = 'external_reference' AND (
                EXISTS (SELECT 1 FROM photo_observations WHERE photo_id = NEW.id)
                OR EXISTS (SELECT 1 FROM photo_sessions WHERE photo_id = NEW.id))
            BEGIN SELECT RAISE(ABORT, 'External reference cannot be personal observation evidence'); END;
            """
        return sql
    }()
}
