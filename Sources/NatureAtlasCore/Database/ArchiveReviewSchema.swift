enum ArchiveReviewSchema {
    static let versionSix = """
    CREATE INDEX observations_year_idx ON observations(substr(observed_on,1,4),taxon_id) WHERE deleted_at IS NULL;
    CREATE INDEX observations_location_date_idx ON observations(location_id,observed_on) WHERE deleted_at IS NULL;
    CREATE INDEX photos_year_person_idx ON photos(substr(COALESCE(corrected_capture_local,capture_local),1,4),photographer_person_id)
        WHERE deleted_at IS NULL AND file_state='ready' AND media_role='personal';
    CREATE INDEX photo_taxa_photo_status_idx ON photo_taxa(photo_id,status) WHERE deleted_at IS NULL;
    CREATE INDEX observation_import_item_status_idx ON observation_import_items(status,batch_id) WHERE deleted_at IS NULL;
    """
}
