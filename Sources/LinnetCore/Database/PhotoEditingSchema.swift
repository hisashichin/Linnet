import Foundation

enum PhotoEditingSchema {
    static let versionFive: String = {
        var sql = """
        CREATE INDEX photo_taxa_taxon_status_idx ON photo_taxa(taxon_id,status,photo_id) WHERE deleted_at IS NULL;
        CREATE INDEX photo_observations_observation_idx ON photo_observations(observation_id) WHERE deleted_at IS NULL;
        CREATE INDEX observations_taxon_date_idx ON observations(taxon_id,identification_status,observed_on) WHERE deleted_at IS NULL;
        CREATE INDEX photos_browse_idx ON photos(file_state,media_role,photographer_person_id,is_featured) WHERE deleted_at IS NULL;
        """
        for action in ["INSERT", "UPDATE"] {
            sql += """
            CREATE TRIGGER photo_taxa_cover_\(action.lowercased()) BEFORE \(action) ON photo_taxa
            WHEN NEW.is_representative=1 AND NEW.deleted_at IS NULL AND (
                NOT EXISTS(SELECT 1 FROM photos WHERE id=NEW.photo_id AND media_role='personal' AND file_state='ready' AND deleted_at IS NULL)
                OR NOT EXISTS(SELECT 1 FROM taxa WHERE id=NEW.taxon_id AND deleted_at IS NULL))
            BEGIN SELECT RAISE(ABORT, 'External reference or unavailable photo cannot be a species cover'); END;
            """
        }
        sql += """
        CREATE TRIGGER photos_cover_guard BEFORE UPDATE OF media_role,file_state,deleted_at ON photos
        WHEN (NEW.media_role!='personal' OR NEW.file_state!='ready' OR NEW.deleted_at IS NOT NULL)
            AND EXISTS(SELECT 1 FROM photo_taxa WHERE photo_id=NEW.id AND is_representative=1 AND deleted_at IS NULL)
        BEGIN SELECT RAISE(ABORT, 'External reference or unavailable photo cannot be a species cover'); END;
        DROP TRIGGER photos_reference_role;
        CREATE TRIGGER photos_reference_role BEFORE UPDATE OF media_role ON photos
        WHEN NEW.media_role='external_reference' AND (
            EXISTS(SELECT 1 FROM photo_observations WHERE photo_id=NEW.id AND deleted_at IS NULL)
            OR EXISTS(SELECT 1 FROM photo_sessions WHERE photo_id=NEW.id AND deleted_at IS NULL))
        BEGIN SELECT RAISE(ABORT, 'External reference cannot be personal observation evidence'); END;
        """
        for table in ["photo_observations", "photo_sessions"] {
            for action in ["INSERT", "UPDATE"] {
                sql += """
                DROP TRIGGER \(table)_personal_\(action.lowercased());
                CREATE TRIGGER \(table)_personal_\(action.lowercased()) BEFORE \(action) ON \(table)
                WHEN NEW.deleted_at IS NULL AND (SELECT media_role FROM photos WHERE id=NEW.photo_id)!='personal'
                BEGIN SELECT RAISE(ABORT, 'External reference cannot be personal observation evidence'); END;
                """
            }
        }
        return sql
    }()
}
