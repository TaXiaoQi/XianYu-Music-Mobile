use super::{
    cover_index_init, cover_lookup, cover_prewarm, cover_resolve, get_library_folders,
    library_load_bundle, write_library_snapshot,
};
use std::fs;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

fn temp_case(name: &str) -> PathBuf {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!("xianyu_{name}_{nonce}"));
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn library_bundle_and_snapshot_written_by_api() {
    let dir = temp_case("bundle");
    let db_path = dir.join("library.db").to_string_lossy().into_owned();
    let folders_json = get_library_folders(db_path.clone()).unwrap();
    assert_eq!(folders_json, "[]");

    let bundle = library_load_bundle(db_path).unwrap();
    assert_eq!(bundle.len(), 6);
    assert_eq!(bundle[0], "[]");
    assert_eq!(bundle[4], "[]");
    assert_eq!(bundle[5].len(), 64);

    let snap_path = dir
        .join("library_snapshot.bin")
        .to_string_lossy()
        .into_owned();
    write_library_snapshot(snap_path.clone(), bundle).unwrap();
    let bytes = fs::read(&snap_path).unwrap();
    assert!(bytes.starts_with(b"XYLIBS01"));
    let _ = fs::remove_dir_all(&dir);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn cover_index_negative_result_persists_across_reinit() {
    let dir = temp_case("cover_index");
    let db_path = dir.join("library.db").to_string_lossy().into_owned();
    let cache_root = dir.join("cover_cache").to_string_lossy().into_owned();
    let _ = get_library_folders(db_path.clone()).unwrap();

    let loaded = cover_index_init(db_path.clone(), cache_root.clone()).unwrap();
    assert_eq!(loaded, 0);
    assert!(cover_lookup(db_path.clone(), "/not_exist/cold_song.mp3".into(), false,).is_none());

    let resolved = cover_resolve(
        db_path.clone(),
        cache_root.clone(),
        "/not_exist/cold_song.mp3".into(),
        false,
    )
    .await
    .unwrap();
    assert_eq!(resolved, "");
    assert_eq!(
        cover_lookup(db_path.clone(), "/not_exist/cold_song.mp3".into(), false),
        Some(String::new())
    );

    let prewarmed = cover_prewarm(
        db_path.clone(),
        vec![
            "/not_exist/a.mp3".into(),
            "/not_exist/b.mp3".into(),
            "/not_exist/a.mp3".into(),
        ],
    )
    .await
    .unwrap();
    assert_eq!(prewarmed.len(), 2);
    for row in &prewarmed {
        assert!(row.ends_with('\u{1f}'));
    }
    assert_eq!(
        cover_lookup(db_path.clone(), "/not_exist/a.mp3".into(), false),
        Some(String::new())
    );

    cover_index_init(db_path.clone(), cache_root).unwrap();
    assert_eq!(
        cover_lookup(db_path.clone(), "/not_exist/cold_song.mp3".into(), false),
        Some(String::new())
    );
    assert_eq!(
        cover_lookup(db_path.clone(), "/not_exist/b.mp3".into(), false),
        Some(String::new())
    );
    let _ = fs::remove_dir_all(&dir);
}
