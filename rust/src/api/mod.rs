//! 对外暴露给 Flutter（flutter_rust_bridge）的 API 层。
//!
//! flutter_rust_bridge 只扫描本模块，避免把内部实现细节拉进桥接。
//! 新增可被 Dart 调用的函数时，放在这里即可。
//!
//! 约定：复合类型参数/返回值统一用 JSON 字符串传递（serde camelCase），
//! 避免为每个内部结构体生成 Dart 绑定，Dart 侧用 `jsonDecode`/`jsonEncode` 转换。

use flutter_rust_bridge::frb;
use xianyu_core::database::open_conn;
use xianyu_core::music::lyrics::build_structured_lyrics_payload;
use xianyu_core::music::url_resolver::LxUrlSongInfo;

// =========================================================================
// 歌单同步 v2 协议 song_hash（协议单点化，对齐桌面端 host_playlist_song_hashes）
// =========================================================================

/// 批量计算 v2 协议 song_hash。`entries_json` 为 JSON 数组，元素形如
/// `{"path": "lx://...", "name": "...", "artist": "..."}`（在线歌曲带 path，
/// 本地传 null，分类逻辑由 Dart 侧判定）。返回与输入等长的 hash JSON 数组。
pub fn playlist_song_hashes(entries_json: String) -> Result<String, String> {
    #[derive(serde::Deserialize)]
    struct Entry {
        path: Option<String>,
        name: String,
        artist: String,
    }
    let entries: Vec<Entry> = serde_json::from_str(&entries_json).map_err(|e| e.to_string())?;
    let hashes: Vec<String> = entries
        .iter()
        .map(|e| {
            xianyu_core::host_crypto::playlist_song_hash(e.path.as_deref(), &e.name, &e.artist)
        })
        .collect();
    serde_json::to_string(&hashes).map_err(|e| e.to_string())
}

// =========================================================================
// 歌词解析（第三批）
// =========================================================================

/// 解析原始歌词文本（LRC/YRC/QRC/ESLRC/TTML/Lys 等），
/// 返回 [`StructuredLyricsPayload`] 的 JSON（camelCase）。
///
/// 包含 `document`（解析出的多轨结构）、`semanticLines`（语义行）和
/// `displayLines`（可直接用于逐行/逐字播放的展示行，含 translation/romaji）。
/// 解析失败或空文本时返回合法 JSON 结构而非错误。
pub fn parse_lyrics(raw_lyrics: String) -> String {
    serde_json::to_string(&build_structured_lyrics_payload(raw_lyrics))
        .unwrap_or_else(|_| "{}".to_string())
}

// =========================================================================
// 音乐源 URL 直链解析（第二批）
// =========================================================================

/// 搜索音乐源。`source` ∈ `kw`/`kg`/`tx`/`wy`/`mg`。
/// 返回 [`LxSearchItem`] 数组的 JSON；失败返回错误信息。
pub async fn lx_search(source: String, keyword: String, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::lx_search(&source, &keyword, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// QQ 专辑搜索（签名 Desktop 接口 search_type=2）。
/// 返回原始专辑条目数组的 JSON；失败返回错误信息。
pub async fn tx_search_albums(keyword: String, page: u32, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::tx_search_albums(&keyword, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// QQ 专辑曲目（签名 AlbumSongList 接口，按 albumMid）。
/// 返回 [`LxSearchItem`] 数组的 JSON；失败返回错误信息。
pub async fn tx_album_songs(album_mid: String, page: u32, limit: u32) -> Result<String, String> {
    let items = xianyu_core::music::lx_search::tx_album_songs(&album_mid, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// 批量查询 QQ 歌曲时长（UniformRuleCtrl，按 songid，每批≤50）。
/// 入参为 songid 数组 JSON（如 `[123,456]`），返回 `{ "id": 秒 }` 的 JSON。
pub async fn tx_batch_track_interval(song_ids_json: String) -> Result<String, String> {
    let song_ids: Vec<String> = serde_json::from_str(&song_ids_json).map_err(|e| e.to_string())?;
    let map = xianyu_core::music::lx_search::tx_batch_track_interval(&song_ids).await?;
    serde_json::to_string(&map).map_err(|e| e.to_string())
}

/// LX 歌单搜索（kw/kg/tx/wy/mg 原生歌单接口，对齐桌面端 searchLxPlaylists）。
/// 返回归一化 [`xianyu_core::music::lx_catalog::LxPlaylistItem`] 数组的 JSON。
pub async fn lx_search_playlists(
    source: String,
    keyword: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let items =
        xianyu_core::music::lx_catalog::lx_search_playlists(&source, &keyword, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// LX 歌单曲目（对齐桌面端 lxGetPlaylistTracks，含 TX 风控 Web 兜底）。
/// 返回 `{ list: [LxSearchItem], isEnd: bool }` 的 JSON。
pub async fn lx_playlist_tracks(
    source: String,
    playlist_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let result =
        xianyu_core::music::lx_catalog::lx_playlist_tracks(&source, &playlist_id, page, limit)
            .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// LX 专辑曲目（对齐桌面端 lxGetAlbumSongs，kw/kg/tx/wy/mg 原生专辑接口）。
/// 返回 [`xianyu_core::music::lx_search::LxSearchItem`] 数组的 JSON。
/// album_id 无效（可能是回退的专辑名）时返回空数组，由调用方走搜索回退。
pub async fn lx_album_songs(
    source: String,
    album_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    let items =
        xianyu_core::music::lx_catalog::lx_album_songs(&source, &album_id, page, limit).await?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// LX 榜单分组（兜底模块 lx_toplist 的 builtin 后端）。
/// `sources` 为 wy/kg/kw/tx 子集；返回单分组
/// `[{ "title": "音源榜单", "data": [board] }]` 的 JSON（board 含
/// id/title/coverImg/description/source），失败平台跳过。
pub async fn lx_toplist_boards(sources: Vec<String>) -> Result<String, String> {
    let boards = xianyu_core::music::lx_toplist::lx_toplist_boards(&sources).await;
    serde_json::to_string(&boards).map_err(|e| e.to_string())
}

/// LX 榜单歌曲页。返回 `{ "list": [LxSearchItem], "isEnd": bool }` 的 JSON
/// （isEnd=list.len()<limit）。
pub async fn lx_toplist_board_songs(
    source: String,
    board_id: String,
    page: u32,
    limit: u32,
) -> Result<String, String> {
    // 与内部 clamp 规则一致：0 视为默认 30，上限 100，isEnd 按实际 limit 计算
    let limit = if limit == 0 { 30 } else { limit.clamp(1, 100) };
    let list =
        xianyu_core::music::lx_toplist::lx_toplist_board_songs(&source, &board_id, page, limit)
            .await?;
    let is_end = (list.len() as u32) < limit;
    serde_json::to_string(&LxToplistDetailResult { list, is_end }).map_err(|e| e.to_string())
}

/// LX 推荐歌单标签（兜底模块 lx_recommend_sheets 的 builtin 后端）。
/// `sources` 为 wy/kg/kw/tx 子集；返回 `{pinned:[tag], data:[{title,data:[tag]}]}`
/// 的 JSON（tag 含 id/title/digest?/source），失败平台跳过，同名分组按 title 合并。
pub async fn lx_recommend_sheet_tags(sources: Vec<String>) -> Result<String, String> {
    let result = xianyu_core::music::lx_recommend_sheets::lx_recommend_sheet_tags(&sources).await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// LX 按标签取推荐歌单。返回 `{isEnd, data:[sheet]}` 的 JSON（sheet 含
/// id/title/artist/artwork/playCount/worksNum/description/source）；
/// tag_id/digest 空串表示各平台默认标签。
pub async fn lx_recommend_sheets_by_tag(
    source: String,
    tag_id: String,
    digest: String,
    page: u32,
) -> Result<String, String> {
    let result = xianyu_core::music::lx_recommend_sheets::lx_recommend_sheets_by_tag(
        &source, &tag_id, &digest, page,
    )
    .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct LxToplistDetailResult {
    list: Vec<xianyu_core::music::lx_search::LxSearchItem>,
    is_end: bool,
}

// =========================================================================
// 歌词在线抓取（第三批）
// =========================================================================

/// 从指定音源抓取歌词（kg/kw/tx/wy）。
///
/// - `song_info_json`：[`LyricSongInfo`] 的 JSON（camelCase）
///
/// 返回 [`LyricResult`]（含 lyric/tlyric/rlyric/lxlyric）的 JSON；
/// 该音源无歌词返回 `"null"`。
pub async fn fetch_lyric_from_source(
    source: String,
    song_info_json: String,
) -> Result<String, String> {
    let song_info: xianyu_core::music::lyric_fetcher::LyricSongInfo =
        serde_json::from_str(&song_info_json).map_err(|e| e.to_string())?;
    let result =
        xianyu_core::music::lyric_fetcher::fetch_lyric_from_source(source, song_info).await?;
    match result {
        Some(r) => serde_json::to_string(&r).map_err(|e| e.to_string()),
        None => Ok("null".to_string()),
    }
}

/// 解密插件返回的加密歌词密文（QQ QRC / 酷我 e-lrc，3DES+zlib 压缩包 hex）。
/// Baka 系 musicfree 插件 getLyric 的注释即声明「由应用层解密」——Dart 在
/// 密文检测命中后直接调本函数解密复用，避免绕行可能被风控的原生歌词接口。
pub fn decrypt_plugin_lyric(encrypted_hex: String) -> Result<String, String> {
    xianyu_core::music::lyric_fetcher::qrc_decrypt(&encrypted_hex).map_err(String::from)
}

// =========================================================================
// 歌单导入（下沉自桌面端 playlist_fetcher，对齐前端 playlistImport*.ts）
// =========================================================================

/// 从指定音源抓取歌单详情（wy/tx/kw/kg/qishui）。
///
/// - `raw_id`：歌单 ID / 链接 / 短码原文
///
/// 返回 `PlaylistImportResult{source,songs,total,info}`（camelCase）的 JSON；
/// serde 字段名与桌面端契约冻结一致。
pub async fn fetch_playlist_from_source(source: String, raw_id: String) -> Result<String, String> {
    let result =
        xianyu_core::music::playlist_fetcher::fetch_playlist_from_source(source, raw_id).await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// WebDAV 云盘（第四批）
// =========================================================================

/// 测试 WebDAV 连接（列出根目录）。
pub async fn webdav_test_connection(source_json: String) -> Result<(), String> {
    let source = xianyu_core::remote::types::parse_remote_source(&source_json)?;
    xianyu_core::remote::webdav::test_connection(&source)
        .await
        .map_err(String::from)
}

/// 按表单连接信息浏览 WebDAV 目录（新增源未保存时也可浏览，返回 [`RemoteFileEntry[]`] JSON）。
pub async fn webdav_browse_directory(source_json: String, path: String) -> Result<String, String> {
    let source = xianyu_core::remote::types::parse_remote_source(&source_json)?;
    let entries = xianyu_core::remote::webdav::list_directory(
        xianyu_core::remote::webdav::shared_client().map_err(String::from)?,
        &source,
        &path,
    )
    .await?;
    serde_json::to_string(&entries).map_err(|e| e.to_string())
}

/// 已保存远程源的表单覆盖项（编辑时密码留空则沿用存储密码）。
#[derive(Default, serde::Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct WebdavSourceOverrides {
    pub base_url: Option<String>,
    pub username: Option<String>,
    pub root_path: Option<String>,
}

/// 按已保存远程源测试连接：读取存储凭证（含密码），叠加表单覆盖项后 PROPFIND 根目录。
///
/// 用于编辑场景：密码输入框留空表示沿用原密码，仅测试连接无需先保存。
pub async fn webdav_test_saved_source(
    db_path: String,
    source_id: String,
    overrides_json: String,
) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    let mut source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let overrides: WebdavSourceOverrides = if overrides_json.trim().is_empty() {
        WebdavSourceOverrides::default()
    } else {
        serde_json::from_str(&overrides_json).map_err(|e| e.to_string())?
    };
    if let Some(base_url) = overrides.base_url {
        let trimmed = base_url.trim().trim_end_matches('/').to_string();
        if !trimmed.is_empty() {
            source.base_url = trimmed;
        }
    }
    if overrides.username.is_some() {
        source.username = overrides.username.filter(|v| !v.trim().is_empty());
    }
    if let Some(root_path) = overrides.root_path {
        let trimmed = root_path.trim().to_string();
        if !trimmed.is_empty() {
            source.root_path = trimmed;
        }
    }
    xianyu_core::remote::webdav::test_connection(&source)
        .await
        .map_err(String::from)
}

// =========================================================================
// 响度归一化（第四批）
// =========================================================================

/// 播放前直接读取文件 ReplayGain 标签并计算 Linear Gain（无 DB 缓存）。
///
/// 无标签 / 读取失败返回 1.0（原始音量播放）。
pub fn loudness_playback_gain_for_file(
    file_path: String,
    gain_offset_db: f32,
    prevent_clipping: bool,
) -> f32 {
    let path = std::path::Path::new(&file_path);
    let Some((tag_gain, tag_peak)) =
        xianyu_core::player::loudness::extract_replaygain_from_path(path)
    else {
        return 1.0;
    };
    let record = xianyu_core::player::loudness::LoudnessRecord {
        song_id: 0,
        song_path: file_path,
        loudness_lufs: None,
        estimated_loudness_lufs: None,
        sample_peak: None,
        true_peak: None,
        tag_track_gain_db: Some(tag_gain as f64),
        tag_track_peak: tag_peak.map(|p| p as f64),
        tag_album_gain_db: None,
        tag_album_peak: None,
        tag_r128_track_gain_db: None,
        tag_r128_album_gain_db: None,
        file_size: 0,
        file_modified_at: 0,
        scan_source: "tag_replaygain".to_string(),
        analyzer_name: None,
        analyzer_version: 1,
        scan_status: "scanned".to_string(),
        scanned_at: None,
        error_message: None,
    };
    xianyu_core::player::loudness::calculate_playback_gain(
        &record,
        gain_offset_db,
        prevent_clipping,
    )
}

// =========================================================================
// 听歌统计（第五批）
// =========================================================================

/// 记录一次播放事件（含聚合统计与播放历史）。
///
/// - `db_path`：SQLite 数据库文件路径
/// - `payload_json`：[`RecordPlayPayload`] 的 JSON（camelCase，如
///   `{"songPath":"...","listenedMs":30000,"durationMs":195000,"title":"...","artist":"..."}`）
pub fn stats_record_play(db_path: String, payload_json: String) -> Result<(), String> {
    let payload: xianyu_core::statistics::RecordPlayPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    let mut conn = open_conn(&db_path)?;
    xianyu_core::statistics::record_play(&mut conn, payload).map_err(String::from)
}

/// 获取三个周期的听歌时长（日/周/总），返回 JSON 秒数。
pub fn stats_get_listen_durations(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let v = xianyu_core::statistics::get_listen_durations(&conn)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// 获取行为统计（Top 歌曲/歌手/专辑、时段分布、近期活跃）。
///
/// - `time_range_json`：[`TimeRange`] 的 JSON（如 `{"type":"Days30"}`）
pub fn stats_get_behavior_stats(
    db_path: String,
    time_range_json: String,
) -> Result<String, String> {
    let tr: xianyu_core::statistics::TimeRange =
        serde_json::from_str(&time_range_json).map_err(|e| e.to_string())?;
    let conn = open_conn(&db_path)?;
    let v = xianyu_core::statistics::get_behavior_stats(&conn, tr)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// 获取最近播放历史（去重，按播放时间倒序）。
pub fn stats_get_recent_history(db_path: String, limit: Option<usize>) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let v = xianyu_core::statistics::get_recent_history(&conn, limit)?;
    serde_json::to_string(&v).map_err(|e| e.to_string())
}

/// 添加一条最近播放记录。
pub fn stats_add_to_history(db_path: String, song_path: String) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::statistics::add_to_history(&conn, song_path).map_err(String::from)
}

/// 清空最近播放历史。
pub fn stats_clear_recent_history(db_path: String) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::statistics::clear_recent_history(&conn).map_err(String::from)
}

/// 从最近播放历史移除指定歌曲。
pub fn stats_remove_from_recent_history(
    db_path: String,
    song_paths: Vec<String>,
) -> Result<(), String> {
    let mut conn = open_conn(&db_path)?;
    xianyu_core::statistics::remove_from_recent_history(&mut conn, song_paths).map_err(String::from)
}

// =========================================================================
// 音乐库扫描（第六批）
// =========================================================================

/// 增量扫描一个音乐文件夹，将新增/更新/删除写入数据库，返回该文件夹全部歌曲 JSON。
///
/// - `db_path`：SQLite 数据库文件路径
/// - `folder_path`：要扫描的文件夹路径
/// - `minimum_duration_seconds`：低于该时长的歌曲被过滤（0 表示不过滤）
pub fn scan_music_folder(
    db_path: String,
    folder_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
    allowed_formats: Option<Vec<String>>,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let options =
        xianyu_core::music::scanner::ScanOptions::new(minimum_duration_seconds, allowed_formats)
            .with_minimum_file_size_bytes(minimum_file_size_bytes.map(|v| v.max(0) as u64));
    let cover_cache_dir = xianyu_core::music::scanner::derive_cover_cache_dir(&db_path);
    let songs = xianyu_core::music::scanner::scan_single_directory_internal(
        folder_path,
        db_conn,
        None,
        None,
        1,
        1,
        options,
        cover_cache_dir,
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

/// Android SAF：从一个已被 Android 侧通过 ContentResolver 打开的 fd 解析单个音频，
/// 返回曲库 [`Song`] JSON。读取走 `/proc/self/fd/<fd>`，解析逻辑与路径扫描完全一致。
pub fn parse_audio_from_fd_android(
    fd: i32,
    file_name: String,
    path_key: String,
    format: String,
) -> Result<String, String> {
    let song = xianyu_core::music::scanner::parse_song_from_fd(fd, &file_name, &path_key, &format)
        .ok_or_else(|| format!("无法解析音频（fd={fd}）"))?;
    serde_json::to_string(&song).map_err(|e| e.to_string())
}

/// Android SAF：从已物化到应用内部存储的真实文件路径解析单个音频。
///
/// 解析逻辑与路径扫描完全一致，`path_key` 仍为稳定的 SAF content URI，作为
/// 曲库 [`Song`].path 主键；`file_name` 用于派生展示用 name/title。
/// 相比读取 `/proc/self/fd/{fd}`，真实路径读取在部分机型/提供方下更可靠。
pub fn parse_audio_from_path_android(
    file_path: String,
    file_name: String,
    path_key: String,
    format: String,
) -> Result<String, String> {
    let path = std::path::Path::new(&file_path);
    let song = xianyu_core::music::scanner::parse_song_from_file_with_name(
        path, &file_name, &path_key, &format,
    )
    .ok_or_else(|| format!("无法解析音频（file={file_path}）"))?;
    serde_json::to_string(&song).map_err(|e| e.to_string())
}

/// Android SAF：从物化后的真实文件路径提取内嵌封面，缓存别名按 `source_key`（content URI）。
pub fn extract_song_cover_thumbnail_from_path(
    cache_root: String,
    source_key: String,
    real_path: String,
) -> Result<String, String> {
    let cache_dir =
        xianyu_core::music::covers::get_cover_cache_dir(std::path::Path::new(&cache_root));
    std::thread::spawn(move || {
        xianyu_core::music::covers::get_or_create_thumbnail_from_path(
            &source_key,
            std::path::Path::new(&real_path),
            &cache_dir,
        )
    })
    .join()
    .map_err(|_| "缩略图生成线程异常".to_string())?
    .ok_or_else(|| "无内嵌封面".to_string())
}

/// Android SAF：把一批已解析歌曲增量提交到 `folder_key`（SAF tree documentId）名下。
/// 复用桌面同款增量 diff，保证新增/变更/删除在库内一致。
///
/// `enumerated_paths`：本轮 Documents 枚举到的全部音频 path_key 全集（含解析
/// 失败但真实存在的文件），用于删除对账——全集外的 content:// 记录即已删除
/// 文件，从库中移除。None = 不对账（沿用旧口径，桌面端无此概念）。
pub fn scan_saf_songs_commit(
    db_path: String,
    folder_key: String,
    songs_json: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
    enumerated_paths: Option<Vec<String>>,
) -> Result<String, String> {
    let songs: Vec<xianyu_core::music::types::Song> =
        serde_json::from_str(&songs_json).map_err(|e| e.to_string())?;
    let mut conn = open_conn(&db_path)?;
    let options = xianyu_core::music::scanner::ScanOptions::new(minimum_duration_seconds, None)
        .with_minimum_file_size_bytes(minimum_file_size_bytes.map(|v| v.max(0) as u64));
    xianyu_core::music::scanner::commit_saf_scan_songs(
        &mut conn,
        &folder_key,
        songs,
        &options,
        enumerated_paths,
    )?;
    Ok("ok".to_string())
}

// =========================================================================
// WebDAV 远程源管理（第七批）
// =========================================================================

/// 列出全部远程源（返回 [`RemoteSource`] 数组 JSON）。
pub fn list_remote_sources(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let sources = xianyu_core::remote::repository::list_sources(&conn)?;
    serde_json::to_string(&sources).map_err(|e| e.to_string())
}

/// 新增或更新远程源（按 `RemoteSourceInput` JSON，缺 id 则新增）。
pub fn save_remote_source(db_path: String, source_json: String) -> Result<String, String> {
    let input: xianyu_core::remote::types::RemoteSourceInput =
        serde_json::from_str(&source_json).map_err(|e| e.to_string())?;
    let conn = open_conn(&db_path)?;
    let source = xianyu_core::remote::repository::save_source(&conn, input)?;
    serde_json::to_string(&source).map_err(|e| e.to_string())
}

/// 删除远程源及其关联歌曲。
pub fn remove_remote_source(db_path: String, source_id: String) -> Result<(), String> {
    let mut conn = open_conn(&db_path)?;
    xianyu_core::remote::repository::remove_source(&mut conn, &source_id).map_err(String::from)
}

/// 同步远程源：扫描远程目录、增量解析并写入音乐库。
///
/// - `cache_root`：远程音频缓存根目录（调用方传入 app 缓存目录）
/// - `source_id`：远程源 id
///
/// 返回 [`RemoteSyncResult`] JSON。
pub async fn sync_remote_source(
    db_path: String,
    cache_root: String,
    source_id: String,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let result = xianyu_core::music::remote_scanner::sync_source(
        std::path::Path::new(&cache_root),
        &db_path,
        db_conn,
        source,
    )
    .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 查询远程音频缓存占用（返回 [`RemoteCacheUsage`] JSON）。
pub fn get_remote_cache_usage(cache_root: String) -> Result<String, String> {
    let usage = xianyu_core::remote::cache::cache_usage(std::path::Path::new(&cache_root))?;
    serde_json::to_string(&usage).map_err(|e| e.to_string())
}

/// 清空远程音频缓存（返回清空后 [`RemoteCacheUsage`] JSON）。
pub fn clear_remote_cache(cache_root: String) -> Result<String, String> {
    let usage = xianyu_core::remote::cache::clear_cache(std::path::Path::new(&cache_root))?;
    serde_json::to_string(&usage).map_err(|e| e.to_string())
}

/// 解析远程音乐播放来源：已缓存返回本地路径，未缓存返回直链流。
///
/// 返回 `{"kind":"cached","path":...}` 或 `{"kind":"stream","url":...,...}` JSON。
pub fn remote_playback_source(db_path: String, remote_uri: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let source = xianyu_core::remote::cache::remote_playback_source(&conn, &remote_uri)?;
    serde_json::to_string(&source).map_err(|e| e.to_string())
}

// =========================================================================
// 账号认证（第八批）
// =========================================================================

/// 向账号 API 发起带签名的 POST 请求（返回响应 JSON）。
pub async fn auth_authed_request(
    data_dir: String,
    action: String,
    body_json: String,
    fetch_timeout_ms: Option<u64>,
) -> Result<String, String> {
    let body: serde_json::Value = serde_json::from_str(&body_json).map_err(|e| e.to_string())?;
    let payload = xianyu_core::music::auth::authed_request(
        std::path::Path::new(&data_dir),
        action,
        body,
        fetch_timeout_ms,
    )
    .await?;
    serde_json::to_string(&payload).map_err(|e| e.to_string())
}

/// 保存认证凭证（token + user JSON 写入 auth 目录）。
pub fn auth_save_credentials(
    data_dir: String,
    token: String,
    user_json: String,
) -> Result<(), String> {
    let user: serde_json::Value = serde_json::from_str(&user_json).map_err(|e| e.to_string())?;
    xianyu_core::music::auth::save_auth_credentials(std::path::Path::new(&data_dir), token, user)
        .map_err(String::from)
}

/// 读取认证凭证（返回 `AuthCredentials` JSON 或 null）。
pub fn auth_get_credentials(data_dir: String) -> Result<String, String> {
    let credentials =
        xianyu_core::music::auth::get_auth_credentials(std::path::Path::new(&data_dir))?;
    serde_json::to_string(&credentials).map_err(|e| e.to_string())
}

/// 清除认证凭证。
pub fn auth_clear_credentials(data_dir: String) -> Result<(), String> {
    xianyu_core::music::auth::clear_auth_credentials(std::path::Path::new(&data_dir))
        .map_err(String::from)
}

/// 设置 API 基地址。
pub fn auth_set_base_url(data_dir: String, base_url: String) -> Result<(), String> {
    xianyu_core::music::auth::set_auth_base_url(std::path::Path::new(&data_dir), base_url)
        .map_err(String::from)
}

/// 设置 API 签名密钥。
pub fn auth_set_api_secret(data_dir: String, api_secret: String) -> Result<(), String> {
    xianyu_core::music::auth::set_auth_api_secret(std::path::Path::new(&data_dir), api_secret)
        .map_err(String::from)
}

// =========================================================================
// 音乐库管理（第九批）
// =========================================================================

/// 读取音乐库文件夹（返回 `LibraryFolder[]` JSON，含歌曲数）。
pub fn get_library_folders(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let folders = xianyu_core::music::library::get_library_folders(&conn)?;
    serde_json::to_string(&folders).map_err(|e| e.to_string())
}

/// 新增音乐库文件夹。
pub fn add_library_folder(db_path: String, path: String) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::music::library::add_library_folder(&conn, path).map_err(String::from)
}

/// 移除音乐库文件夹及其后代歌曲。
pub fn remove_library_folder(db_path: String, path: String) -> Result<(), String> {
    let mut conn = open_conn(&db_path)?;
    xianyu_core::music::library::remove_library_folder(&mut conn, path).map_err(String::from)
}

/// 读取全部本地曲库歌曲（返回 `LibrarySong[]` JSON）。
pub fn get_library_songs_cached(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let songs = xianyu_core::music::library::get_library_songs_cached(&conn)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

/// 用户手动「从曲库移除 / 恢复」：记录级操作，不动文件、不动收藏与歌单条目。
/// `hidden = true` 把 `paths` 从曲库隐去（excluded_by_user=1），`false` 恢复。
/// 与扫描门槛（scan_excluded）分列存放，重扫不会把隐藏的算回来。
/// 返回受影响行数。
pub fn set_library_songs_hidden(
    db_path: String,
    paths: Vec<String>,
    hidden: bool,
) -> Result<u32, String> {
    if paths.is_empty() {
        return Ok(0);
    }
    let conn = open_conn(&db_path)?;
    let empty: Vec<String> = Vec::new();
    let affected = if hidden {
        xianyu_core::music::library::set_songs_user_excluded(&conn, &empty, &paths)
    } else {
        xianyu_core::music::library::set_songs_user_excluded(&conn, &paths, &empty)
    }?;
    Ok(u32::try_from(affected).unwrap_or(u32::MAX))
}

/// 已被用户移出曲库的歌曲（文件仍在磁盘），供「已隐藏的歌曲」恢复页使用。
/// 返回 `LibrarySong[]` JSON。
pub fn list_hidden_library_songs(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let songs = xianyu_core::music::library::list_user_excluded_songs(&conn)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

// =========================================================================
// 曲库移除（三档语义 / 回收站 / 计划与报告全部来自 xianyu_core::music::removal）
// 这里只做「原语 + JSON」的薄包装：平台差异（SAF 删除、MediaStore 确认）
// 由 Dart 侧派发，核心不阻塞等平台回调。
// =========================================================================

fn removal_json<T: serde::Serialize>(value: &T) -> Result<String, String> {
    serde_json::to_string(value).map_err(|e| e.to_string())
}

/// 生成移除计划：条目分类为真实路径 / SAF 文档，并列出需要平台通道的路径。
/// 返回 `RemovalPlan` JSON。
pub fn removal_build_plan(paths: Vec<String>, mode: String) -> Result<String, String> {
    let mode = xianyu_core::music::removal::RemovalMode::parse(&mode)?;
    let plan = xianyu_core::music::removal::build_plan(&paths, mode);
    removal_json(&plan)
}

/// 把真实路径文件移入回收站（SAF 条目会标 platform_required 交回 Dart）。
/// 返回 `RemovalReport` JSON。
pub fn removal_move_to_trash(trash_root: String, paths: Vec<String>) -> Result<String, String> {
    let report =
        xianyu_core::music::removal::move_into_trash(std::path::Path::new(&trash_root), &paths);
    removal_json(&report)
}

/// 直接删除真实路径文件（SAF 条目同样交回 Dart）。
/// 返回 `RemovalReport` JSON。
pub fn removal_delete_files(paths: Vec<String>) -> Result<String, String> {
    let report = xianyu_core::music::removal::delete_files(&paths);
    removal_json(&report)
}

/// 从曲库隐去 / 恢复（记录级，不动文件）。返回受影响行数。
pub fn removal_set_hidden(
    db_path: String,
    paths: Vec<String>,
    hidden: bool,
) -> Result<u32, String> {
    let conn = open_conn(&db_path)?;
    let affected = if hidden {
        xianyu_core::music::removal::mark_hidden(&conn, &paths)
    } else {
        xianyu_core::music::removal::unhide(&conn, &paths)
    }?;
    Ok(u32::try_from(affected).unwrap_or(u32::MAX))
}

/// 回收站条目列表（按搬入时间升序）。返回 `TrashEntry[]` JSON。
pub fn removal_trash_list(trash_root: String) -> Result<String, String> {
    let entries = xianyu_core::music::removal::list_trash(std::path::Path::new(&trash_root));
    removal_json(&entries)
}

/// 从回收站恢复单个槽位。返回 `RestoreOutcome` 的 JSON 字符串
/// （`"restored"` / `"target_exists"` / `"missing"`）。
pub fn removal_trash_restore(
    trash_root: String,
    slot: String,
    target_override: Option<String>,
) -> Result<String, String> {
    let outcome = xianyu_core::music::removal::restore_from_trash(
        std::path::Path::new(&trash_root),
        &slot,
        target_override.as_deref(),
    )?;
    removal_json(&outcome)
}

/// 永久清空指定槽位，返回清掉的条数。
pub fn removal_trash_purge(trash_root: String, slots: Vec<String>) -> Result<u32, String> {
    let purged =
        xianyu_core::music::removal::purge_trash(std::path::Path::new(&trash_root), &slots);
    Ok(u32::try_from(purged).unwrap_or(u32::MAX))
}

/// 按默认配额收敛回收站，返回 `QuotaReport` JSON。
pub fn removal_trash_enforce_quota(trash_root: String) -> Result<String, String> {
    let report = xianyu_core::music::removal::enforce_quota(std::path::Path::new(&trash_root))?;
    removal_json(&report)
}

/// 回收站占用：返回 `{"entries":N,"bytes":M}` JSON。
pub fn removal_trash_usage(trash_root: String) -> Result<String, String> {
    let (entries, bytes) =
        xianyu_core::music::removal::trash_usage(std::path::Path::new(&trash_root));
    removal_json(&serde_json::json!({"entries": entries, "bytes": bytes}))
}

/// 宿主平台 → 本地音乐文件管理能力矩阵（JSON）。
///
/// 平台标识由 Dart 侧传入（android / ios / harmony_os / windows / linux /
/// macos / watch_android / watch_harmonyos）——core 是跨平台静态库，不靠
/// 编译期 cfg 猜测宿主。同步函数：只查表，无 IO，供 UI 首帧直接用。
#[flutter_rust_bridge::frb(sync)]
pub fn library_capabilities(platform: String) -> Result<String, String> {
    let caps = xianyu_core::music::library_platform::caps_for_name(&platform);
    serde_json::to_string(&caps).map_err(|e| e.to_string())
}

/// 按路径批量查询歌曲（返回 `LibrarySong[]` JSON）。
pub fn get_library_songs_by_paths(db_path: String, paths: Vec<String>) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let songs = xianyu_core::music::library::get_library_songs_by_paths(&conn, paths)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

/// 搜索本地音乐库（返回 `LibrarySong[]` JSON）。
pub fn search_library_songs(
    db_path: String,
    query: String,
    limit: Option<usize>,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let songs = xianyu_core::music::library::search_library_songs(&conn, query, limit)?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

/// 读取歌手目录（返回 `ArtistCatalogItem[]` JSON）。
pub fn get_library_artist_catalog(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let items = xianyu_core::music::library::get_library_artist_catalog(&conn)?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// 读取专辑目录（返回 `AlbumCatalogItem[]` JSON）。
pub fn get_library_album_catalog(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let items = xianyu_core::music::library::get_library_album_catalog(&conn)?;
    serde_json::to_string(&items).map_err(|e| e.to_string())
}

/// 按歌手名获取歌曲路径列表。
pub fn get_library_song_paths_by_artist(
    db_path: String,
    artist_name: String,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let paths = xianyu_core::music::library::get_library_song_paths_by_artist(&conn, artist_name)?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

/// 按专辑 key 获取歌曲路径列表。
pub fn get_library_song_paths_by_album(
    db_path: String,
    album_key: String,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let paths = xianyu_core::music::library::get_library_song_paths_by_album(&conn, album_key)?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

/// 文件夹视图的歌曲路径列表（支持查询过滤与排序）。
///
/// - `sort_mode`：`"title"`/`"name"`/`"artist"`/`"addedAt"`/`"addedAtAsc"`/`"trackNumber"`
pub fn get_library_song_paths_for_folder_view(
    db_path: String,
    folder_path: String,
    query: Option<String>,
    sort_mode: String,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let mode = xianyu_core::music::library::parse_folder_song_sort_mode(&sort_mode)?;
    let paths = xianyu_core::music::library::get_library_song_paths_for_folder_view(
        &conn,
        folder_path,
        query,
        mode,
    )?;
    serde_json::to_string(&paths).map_err(|e| e.to_string())
}

/// 递归构建音乐库文件夹目录树（返回 `FolderNode[]` JSON）。
pub fn get_library_hierarchy(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let tree = xianyu_core::music::library::get_library_hierarchy(&conn)?;
    serde_json::to_string(&tree).map_err(|e| e.to_string())
}

/// 单次查询曲库五段 JSON（songs/folders/artists/albums/hierarchy）+ 内容指纹。
///
/// 共享连接（首次打开后复用，不再每次建连/迁移），返回 6 项：
/// 前 5 项为 JSON 字符串，最后 1 项为 SHA-256 内容指纹（与快照一致）。
pub fn library_load_bundle(db_path: String) -> Result<Vec<String>, String> {
    let conn_arc = xianyu_core::database::shared_conn(&db_path)?;
    let guard = conn_arc.lock().map_err(|_| "数据库锁异常".to_string())?;
    let (mut parts, hash) =
        xianyu_core::music::library_snapshot::load_bundle(&guard).map_err(String::from)?;
    parts.push(hash);
    Ok(parts)
}

/// 将曲库 bundle（5 段 JSON + 指纹，来自 [library_load_bundle]）原子写入快照文件。
pub fn write_library_snapshot(snapshot_path: String, bundle: Vec<String>) -> Result<(), String> {
    if bundle.len() != 6 {
        return Err("曲库快照数据格式错误".to_string());
    }
    xianyu_core::music::library_snapshot::write_snapshot(
        std::path::Path::new(&snapshot_path),
        &bundle[..5],
        &bundle[5],
    )
    .map_err(String::from)
}

// =========================================================================
// 封面缓存管理（第十批）
// =========================================================================

/// 封面索引同步查表（热路径零 IO/零 FFI 等待）：
/// - 非空字符串 = 命中缓存文件路径；
/// - 空字符串 = 持久化「无图」负缓存仍在有效期内；
/// - null = 索引未热或未知，需异步 [cover_resolve]。
#[flutter_rust_bridge::frb(sync)]
pub fn cover_lookup(db_path: String, song_path: String, high_quality: bool) -> Option<String> {
    xianyu_core::music::cover_index::lookup_cover_sync(&db_path, &song_path, high_quality)
}

/// 启动时加载封面路径索引到内存（一次 SELECT）；返回加载条目数。
pub fn cover_index_init(db_path: String, cache_root: String) -> Result<usize, String> {
    xianyu_core::music::cover_index::init_cover_index(&db_path, std::path::Path::new(&cache_root))
        .map_err(String::from)
}

/// 异步解析单首封面（共享连接 + 回写持久/内存索引）；返回空串表示确认无图。
pub async fn cover_resolve(
    db_path: String,
    cache_root: String,
    song_path: String,
    high_quality: bool,
) -> Result<String, String> {
    xianyu_core::music::cover_index::resolve_cover_explicit(
        &db_path,
        std::path::Path::new(&cache_root),
        &song_path,
        high_quality,
    )
    .await
    .map_err(String::from)
}

/// 批量预取封面（≤96 首，未命中项并发解析；结果条目格式 `songPath\u{1f}cachePath`，
/// cachePath 为空表示确认无图）。
pub async fn cover_prewarm(
    db_path: String,
    song_paths: Vec<String>,
) -> Result<Vec<String>, String> {
    let map = xianyu_core::music::cover_index::prewarm_covers(&db_path, song_paths)
        .await
        .map_err(String::from)?;
    Ok(map
        .into_iter()
        .map(|(song, path)| format!("{song}\u{1f}{path}"))
        .collect())
}

/// 获取歌曲缩略图封面（远程 URI 先缓存到本地），返回缓存路径字符串。
pub async fn get_song_cover_thumbnail(
    db_path: String,
    cache_root: String,
    path: String,
) -> Result<String, String> {
    xianyu_core::music::cover_index::resolve_cover_explicit(
        &db_path,
        std::path::Path::new(&cache_root),
        &path,
        false,
    )
    .await
    .map_err(String::from)
}

/// 获取歌曲高清封面（远程 URI 先缓存到本地），返回缓存路径字符串。
pub async fn get_song_cover(
    db_path: String,
    cache_root: String,
    path: String,
) -> Result<String, String> {
    xianyu_core::music::cover_index::resolve_cover_explicit(
        &db_path,
        std::path::Path::new(&cache_root),
        &path,
        true,
    )
    .await
    .map_err(String::from)
}

/// 扫描 SAF 歌曲时从已打开的 fd 提取内嵌封面并写入封面缓存。
///
/// 读文件走 `/proc/self/fd/{fd}`，按 content URI 路径哈希写别名，使列表展示时
/// `get_song_cover_thumbnail` 能直接命中缓存而无需再读 content URI。返回缓存路径。
pub fn extract_song_cover_thumbnail_from_fd(
    cache_root: String,
    path: String,
    fd: i32,
) -> Result<String, String> {
    let cache_dir =
        xianyu_core::music::covers::get_cover_cache_dir(std::path::Path::new(&cache_root));
    std::thread::spawn(move || {
        xianyu_core::music::covers::get_or_create_thumbnail_from_fd(&path, fd, &cache_dir)
    })
    .join()
    .map_err(|_| "缩略图生成线程异常".to_string())?
    .ok_or_else(|| "无内嵌封面".to_string())
}

// =========================================================================
// 文件操作（第十一批）
// =========================================================================

/// 读取并解析歌曲歌词（返回 `StructuredLyricsPayload` JSON）。
pub async fn get_song_lyrics_payload(db_path: String, path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::lyrics::get_song_lyrics_payload(path, db_conn)
        .await
        .map_err(String::from)
}

/// 读取歌曲歌词用于编辑（返回 `SongLyricsForEdit` JSON）。
pub async fn get_song_lyrics_for_edit(path: String) -> Result<String, String> {
    xianyu_core::music::lyrics::get_song_lyrics_for_edit(path)
        .await
        .map_err(String::from)
}

/// 保存歌曲歌词（内嵌或侧边 LRC），返回 `SongLyricsForEdit` JSON。
/// `source` ∈ `"embedded"` / `"sidecar"`。
pub async fn save_song_lyrics(
    path: String,
    lyrics: String,
    source: String,
    source_path: Option<String>,
) -> Result<String, String> {
    let source = match source.as_str() {
        "embedded" => xianyu_core::music::types::LyricsStorageSource::Embedded,
        "sidecar" => xianyu_core::music::types::LyricsStorageSource::Sidecar,
        "empty" => xianyu_core::music::types::LyricsStorageSource::Empty,
        other => return Err(format!("未知歌词存储来源: {other}")),
    };
    xianyu_core::music::lyrics::save_song_lyrics(path, lyrics, source, source_path)
        .await
        .map_err(String::from)
}

/// 读取歌曲完整歌词（内嵌标签 → 侧边 LRC，远程歌曲走源 + 缓存），返回原始歌词文本。
pub async fn get_song_lyrics(db_path: String, path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    xianyu_core::music::lyrics::get_song_lyrics(path, db_conn)
        .await
        .map_err(String::from)
}

/// 保存歌曲信息标签（返回 `SaveSongInfoResponse` JSON）。
pub fn save_song_info(
    db_path: String,
    path: String,
    payload_json: String,
) -> Result<String, String> {
    let mut conn = open_conn(&db_path)?;
    let payload: xianyu_core::music::types::SongInfoEditPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    xianyu_core::music::files::save_song_info(&mut conn, path, payload).map_err(String::from)
}

/// 读取歌曲详情（返回 `SongDetail` JSON）。
pub fn get_song_detail(db_path: String, path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::music::files::get_song_detail(&conn, path).map_err(String::from)
}

// =========================================================================
// 播放会话（第十二批）
// =========================================================================

use xianyu_core::player::session::global_playback_session;
use xianyu_core::player::types::PlaybackSessionData;

/// 保存完整播放会话状态（写入内存 + SQLite）。
pub fn save_playback_session(db_path: String, session_json: String) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    let session: PlaybackSessionData =
        serde_json::from_str(&session_json).map_err(|e| e.to_string())?;
    global_playback_session()
        .save_playback_session(&conn, session)
        .map_err(String::from)
}

/// 从 SQLite 加载播放会话到内存，返回 `PlaybackSessionData` JSON。
pub fn load_playback_session(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    global_playback_session().load_from_db(&conn)?;
    serde_json::to_string(&global_playback_session().get_playback_session())
        .map_err(|e| e.to_string())
}

pub fn update_playback_position(
    db_path: String,
    position_secs: f64,
    is_playing: bool,
) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    global_playback_session()
        .update_playback_position(&conn, position_secs, is_playing)
        .map_err(String::from)
}

// =========================================================================
// 工具箱（第十三批）
// =========================================================================

/// 预览批量重命名（返回 `RenamePreview[]` JSON）。
///
/// - `config_json`：[`RenameConfig`] 的 JSON（camelCase，含 `mode`/`template`/
///   `removeTrackPrefix`/`removeSourcePrefix`）
pub fn preview_rename(root_path: String, config_json: String) -> Result<String, String> {
    let config: xianyu_core::toolbox::RenameConfig =
        serde_json::from_str(&config_json).map_err(|e| e.to_string())?;
    let previews = xianyu_core::toolbox::preview_rename(root_path, config)?;
    serde_json::to_string(&previews).map_err(|e| e.to_string())
}

/// 执行批量重命名（返回成功数）。
///
/// - `operations_json`：[`RenameOperation`] 数组的 JSON（camelCase，含 `originalPath`/`newName`）
pub fn apply_rename(operations_json: String) -> Result<u32, String> {
    let operations: Vec<xianyu_core::toolbox::RenameOperation> =
        serde_json::from_str(&operations_json).map_err(|e| e.to_string())?;
    xianyu_core::toolbox::apply_rename(operations, None).map_err(String::from)
}

/// 刷新指定文件夹歌曲（增量扫描并写库，返回该文件夹全部歌曲 JSON）。
pub fn refresh_folder_songs(
    db_path: String,
    folder_path: String,
    minimum_duration_seconds: Option<u32>,
    minimum_file_size_bytes: Option<i64>,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(conn));
    let cover_cache_dir = xianyu_core::music::scanner::derive_cover_cache_dir(&db_path);
    let songs = xianyu_core::toolbox::refresh_folder_songs(
        db_conn,
        folder_path,
        minimum_duration_seconds,
        minimum_file_size_bytes.map(|v| v.max(0) as u64),
        cover_cache_dir,
    )?;
    serde_json::to_string(&songs).map_err(|e| e.to_string())
}

/// 根据歌曲信息构建下载文件名并解析非冲突完整路径（单次调用）。
///
/// `cek`：可选 CENC 内容密钥（32 位 hex）。非空时强制 `.m4a` 扩展名
/// （CENC 流固定为 MP4/M4A 容器，URL 后缀可能是伪装）。
#[allow(clippy::too_many_arguments)]
pub fn resolve_download_full_path(
    directory: String,
    title: String,
    artist: String,
    album: String,
    url: String,
    quality: String,
    keep_source_filename: bool,
    file_name_style: String,
    overwrite_existing: bool,
    cek: Option<String>,
) -> Result<String, String> {
    xianyu_core::toolbox::resolve_download_full_path(
        directory,
        title,
        artist,
        album,
        url,
        quality,
        keep_source_filename,
        file_name_style,
        overwrite_existing,
        cek,
    )
    .map_err(String::from)
}

// =========================================================================
// USB 独占音频输出（仅 Android）
// =========================================================================

/// 启动 USB 独占播放。返回设备名或错误信息。
/// `device_id` = AAudio 设备 ID（USB DAC），-1 = 默认设备。
/// `bit_perfect` = Bit-perfect 直出（绕过响度/EQ/音效/音量，按源位深整数直出）。
/// `dsd_native_passthrough` = DSD(.dsf/.dff) 原生 DoP 直通开关。
/// `stream_cache_url` = 在线流缓存直读 URL（对齐桌面端 StreamingTempFile 模型，
/// 经 Rust 流缓存 Reader 解码，单上游连接；与预热线程 `stream_cache_begin_url_download`
/// 按 URL 命中同一缓存条目）。`stream_cache_headers` = 直链上游请求头 JSON 对象字符串，
/// 供缓存下载线程冷启动使用。
#[allow(clippy::too_many_arguments)]
pub fn start_usb_exclusive_playback(
    path: String,
    device_id: i32,
    volume: f32,
    start_time_secs: f64,
    is_playing: bool,
    volume_balance_gain: f32,
    equalizer_settings_json: String,
    sound_effect_settings_json: String,
    bit_perfect: bool,
    dsd_native_passthrough: bool,
    shared_mode: bool,
    stream_cache_url: Option<String>,
    stream_cache_headers: Option<String>,
    skip_silence_enabled: bool,
    skip_silence_threshold_db: f32,
    skip_silence_keep_ms: u32,
) -> Result<String, String> {
    let stream_cache_headers: Option<std::collections::HashMap<String, String>> =
        stream_cache_headers.and_then(|s| serde_json::from_str(&s).ok());
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Play {
            path,
            device_id,
            volume,
            start_time_secs,
            is_playing,
            volume_balance_gain,
            equalizer_settings_json,
            sound_effect_settings_json,
            bit_perfect,
            dsd_native_passthrough,
            shared_mode,
            stream_cache_url,
            stream_cache_headers,
            skip_silence_enabled,
            skip_silence_threshold_db,
            skip_silence_keep_ms,
        },
    )
    .map_err(String::from)
}

/// 停止 USB 独占播放并释放设备。
pub fn stop_usb_exclusive_playback() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Stop,
    )
    .ok();
}

/// 暂停 USB 独占播放（保持进度，等待 resume 恢复）。
pub fn pause_usb_exclusive() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Pause,
    )
    .ok();
}

/// 从暂停恢复 USB 独占播放。
pub fn resume_usb_exclusive() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Resume,
    )
    .ok();
}

/// 跳转到指定位置（秒）。
pub fn seek_usb_exclusive(time_secs: f64, is_playing: bool) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::Seek {
            time_secs,
            is_playing,
        },
    )
    .ok();
}

/// 设置用户音量（0.0–1.0）。
pub fn set_usb_exclusive_volume(volume: f32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetVolume(volume),
    )
    .ok();
}

/// 运行时更新独占管线的音量平衡（ReplayGain）目标增益（平滑渐变不断音）。
pub fn set_usb_exclusive_volume_balance_gain(gain: f32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetVolumeBalanceGain(gain),
    )
    .ok();
}

/// 更新 EQ 设置（camelCase JSON）。
pub fn set_usb_exclusive_equalizer(settings_json: String) -> Result<(), String> {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetEqualizer(settings_json),
    )
    .map(|_| ())
    .map_err(String::from)
}

/// 更新音效设置（camelCase JSON）。
pub fn set_usb_exclusive_sound_effect(settings_json: String) -> Result<(), String> {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetSoundEffect(settings_json),
    )
    .map(|_| ())
    .map_err(String::from)
}

/// 运行时切换跳过静音：静音段只保留 `keep_ms`，多出来的丢掉。
/// 位置上报会把丢掉的时长加回去，所以进度条仍按原曲时间轴走。
pub fn set_usb_exclusive_skip_silence(enabled: bool, threshold_db: f32, keep_ms: u32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetSkipSilence {
            enabled,
            threshold_db,
            keep_ms,
        },
    )
    .ok();
}

/// 预排下一首：格式与当前流一致时，当前曲播完直接接上（无缝），
/// 不一致或准备失败会自动退回普通切歌，不需要前端处理。
pub fn set_usb_exclusive_next(
    path: String,
    stream_cache_url: Option<String>,
    stream_cache_headers_json: Option<String>,
) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetNext {
            path,
            stream_cache_url,
            stream_cache_headers_json,
        },
    )
    .ok();
}

/// 取消预排（手动切歌/插队/seek 越界时调用）。
pub fn cancel_usb_exclusive_next() {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::CancelNext,
    )
    .ok();
}

/// 设置曲间交叉淡入淡出时长（毫秒，0 = 关闭）。运行期可改，不用重启管线。
pub fn set_usb_exclusive_crossfade(ms: u32) {
    xianyu_core::player::commands::dispatch_playback_command(
        xianyu_core::player::commands::PlaybackCommand::SetCrossfade(ms),
    )
    .ok();
}

/// 取出并清空当前管线的诊断信息（seek/拼接/交叉/跳过静音等关键事件）。
///
/// 供前端在排查「无缝/淡入淡出/跳静音有没有真的生效」时打日志用。
pub fn take_usb_exclusive_pipeline_diag() -> String {
    if xianyu_core::player::output::is_exclusive_active() {
        return xianyu_core::player::output::take_exclusive_pipeline_diag();
    }
    String::new()
}

/// 查询当前独占播放输出设备/格式信息（JSON），用于前端展示已选输出设备。
pub fn get_usb_exclusive_device_info() -> String {
    xianyu_core::player::output::get_exclusive_device_info()
}

/// 获取当前播放位置（秒）。
pub fn get_usb_exclusive_position_secs() -> f64 {
    xianyu_core::player::output::get_exclusive_position_secs()
}

/// 下载在线歌曲真实音源直链到指定路径（流式写入 + QMC2/CENC 解密），返回最终路径。
///
/// - `headers_json`：可选 HTTP 头 JSON（对象）
/// - `ekey`：可选 QMC2 加密 key（base64）
/// - `cek`：可选 CENC 内容密钥（32 位 hex，如网易 dolby 流），与 `ekey` 互斥
pub async fn download_online_song(
    url: String,
    dest_path: String,
    ekey: Option<String>,
    cek: Option<String>,
    headers_json: String,
) -> Result<String, String> {
    let headers: std::collections::HashMap<String, String> = if headers_json.trim().is_empty() {
        std::collections::HashMap::new()
    } else {
        serde_json::from_str(&headers_json).map_err(|e| e.to_string())?
    };
    xianyu_core::toolbox::download_online_song(url, dest_path, ekey, cek, Some(headers))
        .await
        .map_err(String::from)
}

/// 汽水原生播放取流（lx://qs）：track_v2 → 按品质选档 → PlayAuth→CEK。
/// 返回 JSON：{"url","quality","bitrate","size","headers":{"User-Agent"},"cek"?}
/// （cek 解出失败时为 null，上层按普通直链处理/走换源）
pub async fn resolve_qs_play(track_id: String, quality: String) -> Result<String, String> {
    let payload = xianyu_core::music::lx_search::qs_resolve_play(&track_id, &quality).await?;
    let cek = if payload.play_auth.is_empty() {
        None
    } else {
        xianyu_core::music::lx_search::qs_play_auth_to_cek(&payload.play_auth).ok()
    };
    let result = serde_json::json!({
        "url": payload.url,
        "quality": payload.quality,
        "bitrate": payload.bitrate,
        "size": payload.size,
        "headers": {"User-Agent": xianyu_core::music::lx_search::QS_UA},
        "cek": cek,
    });
    Ok(result.to_string())
}

/// 独立解密 QMC 加密文件（用户手动选择文件的工具入口）。
///
/// 支持三档策略：ekey 直供 / footer 自动提取 → QMC2；QMC1 老格式扩展名 → 固定密钥解密。
/// 解密成功后按内容修正扩展名。返回 JSON
/// `{"status":"decrypted"|"not_encrypted","outputPath":...,"renamedTo":...,"crypto":...}`。
pub fn decrypt_qmc_file_standalone(
    file_path: String,
    ekey: Option<String>,
) -> Result<String, String> {
    xianyu_core::toolbox::decrypt_qmc_file_standalone(file_path, ekey).map_err(String::from)
}

/// 下载后收尾编排：歌词保存 + 封面下载保存 + 元数据嵌入。
///
/// - `request_json`：[`FinalizeDownloadExtrasRequest`] 的 JSON（camelCase）
///
/// 返回 [`FinalizeDownloadExtrasResult`] JSON（camelCase）。
pub async fn finalize_download_extras(request_json: String) -> Result<String, String> {
    let request: xianyu_core::toolbox::FinalizeDownloadExtrasRequest =
        serde_json::from_str(&request_json).map_err(|e| e.to_string())?;
    let result = xianyu_core::toolbox::finalize_download_extras(request).await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 读取下载记录 JSON 文本（文件不存在或损坏时返回 `"{}"`）。
pub async fn read_download_history(data_dir: String) -> Result<String, String> {
    xianyu_core::toolbox::read_download_history(std::path::Path::new(&data_dir))
        .await
        .map_err(String::from)
}

/// 写入下载记录 JSON 文本（整体覆盖，自动创建父目录）。
pub async fn write_download_history(data_dir: String, content: String) -> Result<(), String> {
    xianyu_core::toolbox::write_download_history(std::path::Path::new(&data_dir), content)
        .await
        .map_err(String::from)
}

/// 获取公告（返回解析出的 data JSON 字符串）。
pub async fn fetch_announcement() -> Result<String, String> {
    xianyu_core::toolbox::fetch_announcement()
        .await
        .map_err(String::from)
}

// =========================================================================
// 插件 / 识曲（第十四批）
// =========================================================================

/// 读取插件/文本文件内容（限 `.js/.json/.txt/.m3u/.m3u8`）。
pub fn read_plugin_file(path: String) -> Result<String, String> {
    xianyu_core::plugins::read_plugin_file(path).map_err(String::from)
}

/// 代理图片请求（自动添加 Referer，返回 data URL）。
pub async fn proxy_image(url: String, referer: Option<String>) -> Result<String, String> {
    xianyu_core::plugins::proxy_image(url, referer)
        .await
        .map_err(String::from)
}

/// 将插件解析得到的视频流式写入 `video-background` 缓存，返回缓存文件完整路径。
/// `cache_dir` 为应用缓存根目录（如 Flutter getApplicationCacheDirectory()）。
pub async fn download_video_to_cache(
    cache_dir: String,
    url: String,
    headers: Option<std::collections::HashMap<String, String>>,
) -> Result<String, String> {
    xianyu_core::plugins::download_video_to_cache(cache_dir, url, headers)
        .await
        .map_err(String::from)
}

/// 清理本功能创建的后台视频缓存文件。
/// `cache_dir` 必须与下载时传入的缓存根目录一致。
pub async fn remove_cached_background_video(cache_dir: String, path: String) -> Result<(), String> {
    xianyu_core::plugins::remove_cached_background_video(cache_dir, path)
        .await
        .map_err(String::from)
}

// =========================================================================
// 宿主端平台签名/加密 + 兜底配置验签（移植自桌面端 host_crypto / fallback_verify）
// 供插件脚本 / 前端调用，对齐桌面端同名 Tauri 命令。
// =========================================================================

/// 网易云 weapi 加密。返回 JSON `{"params":..., "encSecKey":...}`。
pub fn host_weapi_encrypt(payload: String) -> String {
    // Core 的 weapi_encrypt 返回 Result（随机源失败不再 panic）；极端失败返回空串由调用方处理。
    match xianyu_core::host_crypto::weapi_encrypt(&payload) {
        Ok((params, enc_sec_key)) => {
            serde_json::json!({ "params": params, "encSecKey": enc_sec_key }).to_string()
        }
        Err(_) => serde_json::json!({ "params": "", "encSecKey": "" }).to_string(),
    }
}

/// 校验服务端下发的兜底配置签名（ed25519，双公钥槽位）。
/// `key_id` 为响应携带的 keyId（可选）：已知 keyId 仅对该槽位严格验签，
/// 缺失/未知则遍历槽位；签名有效且 keyId 未知时返回 key_unknown=true
/// （Dart 层采纳配置并上报 FallbackConfigKeyUnknown 事件）。
/// 返回 `{ "valid": bool, "keyUnknown": bool }` JSON。
pub fn verify_fallback_config_signature(
    config_json: String,
    signature: String,
    key_id: Option<String>,
) -> Result<String, String> {
    let result = xianyu_core::fallback_verify::verify_fallback_config_signature(
        &config_json,
        &signature,
        key_id.as_deref(),
    )?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 校验服务端 check_beta_access 响应签名（ed25519）。返回 true 表示响应可信。
pub fn verify_beta_access_signature(
    device_id: String,
    allowed: bool,
    pending: bool,
    exp: i64,
    signature: String,
) -> Result<bool, String> {
    xianyu_core::fallback_verify::verify_beta_access_signature(
        &device_id, allowed, pending, exp, &signature,
    )
    .map_err(String::from)
}

// =========================================================================
// 插件引擎（QuickJS 沙箱，移植自桌面端 plugin_host）
// =========================================================================

/// 初始化全局插件引擎（首次调用时以 `data_dir` 建立 Cookie/Storage 存储）。
pub fn plugin_engine_init(data_dir: String) -> Result<(), String> {
    xianyu_core::plugin_host::global_engine(&data_dir);
    Ok(())
}

/// 加载 LX 格式插件，返回 `EngineLoadResult` JSON（`ok`/`error`/`metadata`/`logs`）。
pub async fn plugin_engine_load_lx(
    data_dir: String,
    plugin_id: String,
    script: String,
    script_info_json: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine.load_lx(&plugin_id, &script, &script_info_json).await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 加载 MusicFree 格式插件，返回 `EngineLoadResult` JSON。
pub async fn plugin_engine_load_musicfree(
    data_dir: String,
    plugin_id: String,
    script: String,
    user_vars_json: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine
        .load_musicfree(&plugin_id, &script, &user_vars_json)
        .await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 调用插件方法，返回 `EngineCallResult` JSON（`ok`/`error`/`data`/`logs`）。
pub async fn plugin_engine_call(
    data_dir: String,
    plugin_id: String,
    method: String,
    args_json: String,
    user_vars_json: Option<String>,
    timeout_ms: u64,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = engine
        .call(
            &plugin_id,
            &method,
            &args_json,
            user_vars_json.as_deref(),
            timeout_ms,
        )
        .await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 销毁指定插件的沙箱实例。
pub async fn plugin_engine_destroy(data_dir: String, plugin_id: String) -> Result<(), String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    engine.unload(&plugin_id).await;
    Ok(())
}

/// 销毁全部插件沙箱实例。
pub async fn plugin_engine_destroy_all(data_dir: String) -> Result<(), String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    engine.unload_all().await;
    Ok(())
}

// =========================================================================
// 音乐直链解析策略（三端单点，core plugins::resolve_plan）：纯策略无 IO，
// 插件执行仍由端侧编排层驱动。JSON 进出对齐本文件既有插件 API 风格。
// =========================================================================

/// 解析缓存键的歌曲 id：kg 取对应档位 hash、mg 取 copyrightId、其余 songmid。
pub fn plugin_lx_cache_song_id(song_info_json: String, quality: String) -> Result<String, String> {
    xianyu_core::plugins::resolve_plan::lx_cache_song_id(&song_info_json, &quality)
        .map_err(String::from)
}

/// kg 源按请求档位改写 hash（选中档写入 hash + 档位字段并清更高档）。
pub fn plugin_kg_quality_hash_song_info(
    song_info_json: String,
    quality: String,
) -> Result<String, String> {
    xianyu_core::plugins::resolve_plan::kg_quality_hash_song_info(&song_info_json, &quality)
        .map_err(String::from)
}

/// 解析候选计划：启用 lx 插件中声明支持该音源者优先，无声明返回空数组。
pub fn plugin_plan_music_url_resolve(
    plugins_json: String,
    source: String,
) -> Result<String, String> {
    xianyu_core::plugins::resolve_plan::plan_music_url_resolve(&plugins_json, &source)
        .map_err(String::from)
}

/// 从报错文案解析插件自报支持的档位（仅收录梯子内档位）。
pub fn plugin_parse_supported_qualities(
    message: String,
    ladder_json: String,
) -> Result<String, String> {
    xianyu_core::plugins::resolve_plan::parse_supported_qualities(&message, &ladder_json)
        .map_err(String::from)
}

/// 按用户偏好从可用档位里挑一个（空串 = 无可挑）。
pub fn plugin_pick_supported_quality(
    preferred: String,
    fallback: String,
    supported_json: String,
    ladder_json: String,
) -> Result<String, String> {
    xianyu_core::plugins::resolve_plan::pick_supported_quality(
        &preferred,
        &fallback,
        &supported_json,
        &ladder_json,
    )
    .map_err(String::from)
}

/// 报错是否「不支持该档位」类（core error_patterns 收口）。
pub fn plugin_is_unsupported_quality_error(message: String) -> Result<bool, String> {
    Ok(xianyu_core::plugins::error_patterns::is_unsupported_quality(&message))
}

/// 取消正在进行的音频识别。
pub fn cancel_recognize_system_audio() -> Result<(), String> {
    xianyu_core::recognize::cancel_recognize_system_audio().map_err(String::from)
}

/// 使用自定义 PCM 数据识别歌曲（8000Hz/16bit/单声道），返回 `RecognizeResponse` JSON。
pub async fn recognize_with_pcm(pcm: Vec<u8>) -> Result<String, String> {
    let resp = xianyu_core::recognize::recognize_with_pcm(pcm).await?;
    serde_json::to_string(&resp).map_err(|e| e.to_string())
}

// =========================================================================
// 在线播放流式缓存（常规 → 存储空间）
// 与桌面端 SettingsGeneral 的「存储空间」分组对齐。
// =========================================================================

/// 设置在线播放缓存上限（字节）。
pub fn set_stream_cache_max_size_bytes(bytes: u64) {
    xianyu_core::player::stream_cache::set_max_cache_size(bytes);
}

/// 当前在线播放缓存占用（字节）。
pub fn stream_cache_current_bytes() -> u64 {
    xianyu_core::player::stream_cache::current_cache_size()
}

/// 在线播放缓存上限（字节）。
pub fn stream_cache_max_bytes() -> u64 {
    xianyu_core::player::stream_cache::max_cache_size()
}

/// 清空在线播放缓存。
pub fn clear_stream_cache() {
    xianyu_core::player::stream_cache::clear_all();
}

// =========================================================================
// 统计分布 / 重置（对齐桌面端 statistics）
// =========================================================================

// =========================================================================
// 收藏 / 近期目录（对齐桌面端 get_favorite_*/get_recent_*）
// =========================================================================

// =========================================================================
// 封面缓存清理（对齐桌面端 music::covers::clear_cover_cache）
// =========================================================================

// =========================================================================
// LX 音源解析辅助（对齐桌面端 get_lx_cover / 换源 / 缓存清理）
// =========================================================================

/// 获取 LX 音乐源封面 URL。`song_info_json` 为 [`LxUrlSongInfo`] 的 camelCase JSON。
pub async fn get_lx_cover(song_info_json: String) -> Result<String, String> {
    let song_info: LxUrlSongInfo =
        serde_json::from_str(&song_info_json).map_err(|e| e.to_string())?;
    let url = xianyu_core::music::url_resolver::get_lx_cover(song_info).await?;
    serde_json::to_string(&url).map_err(|e| e.to_string())
}

/// 清除 LX 音源 URL 直链缓存。
pub async fn clear_lx_url_cache() -> Result<(), String> {
    xianyu_core::music::url_resolver::clear_lx_url_cache()
        .await
        .map_err(String::from)
}

/// 清除 LX 音源全部缓存（URL 直链 + 搜索结果）。
pub async fn clear_lx_all_cache() -> Result<(), String> {
    if xianyu_core::music::url_resolver::clear_lx_url_cache()
        .await
        .is_err()
    {
        return Err("清除 URL 缓存失败".to_string());
    }
    xianyu_core::music::lx_search::clear_lx_all_cache()
        .await
        .map_err(String::from)
}

/// 查找替代落雪音源（换源匹配，双端通用，对齐桌面端 find_alternative_lx_source）。
///
/// - `failed_sources_json`：已失败音源数组 JSON（如 `["kw","tx"]`）。
///
/// 返回 [`xianyu_core::music::url_resolver::AlternativeSourceResult`] 的 camelCase JSON；
/// 无匹配时返回 `"null"`。URL 解析由 Dart 插件编排层完成。
pub async fn find_alternative_lx_source(
    song_name: String,
    song_artist: String,
    song_duration: f64,
    failed_sources_json: String,
) -> Result<String, String> {
    let failed_sources: Vec<String> =
        serde_json::from_str(&failed_sources_json).map_err(|e| e.to_string())?;
    let result = xianyu_core::music::url_resolver::find_alternative_lx_source(
        song_name,
        song_artist,
        song_duration,
        failed_sources,
    )
    .await?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// 远程源管理增强（对齐桌面端 test_remote_source / precache / list_directory）
// =========================================================================

/// 测试远程源连通性。`source_json` 为 [`RemoteSourceInput`] 的 camelCase JSON。
/// 返回 `{"ok":bool,"message":String}` JSON。
pub async fn test_remote_source(source_json: String) -> Result<String, String> {
    #[derive(serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct TestInput {
        id: Option<String>,
        name: String,
        provider: String,
        base_url: String,
        username: Option<String>,
        password: Option<String>,
        root_path: Option<String>,
    }
    let input: TestInput = serde_json::from_str(&source_json).map_err(|e| e.to_string())?;
    if input.provider != "webdav" {
        return Err("第一版仅支持 WebDAV".to_string());
    }
    let creds = xianyu_core::remote::types::RemoteSourceCredentials {
        id: input.id.unwrap_or_else(|| "test".to_string()),
        name: input.name,
        provider: input.provider,
        base_url: input.base_url.trim().trim_end_matches('/').to_string(),
        username: input.username,
        password: input.password,
        root_path: input.root_path.unwrap_or_else(|| "/".to_string()),
        enabled: true,
        last_sync_at: None,
        last_sync_error: None,
        created_at: xianyu_core::remote::now_seconds(),
        updated_at: xianyu_core::remote::now_seconds(),
    };
    match xianyu_core::remote::webdav::test_connection(&creds).await {
        Ok(()) => Ok(serde_json::json!({ "ok": true, "message": "连接成功" }).to_string()),
        Err(error) => Ok(serde_json::json!({ "ok": false, "message": error }).to_string()),
    }
}

/// 预缓存远程歌曲到本地缓存（`remote_uri` 形如 `remote://<source_id>/<path>`）。
pub async fn precache_remote_song(
    db_path: String,
    cache_root: String,
    remote_uri: String,
) -> Result<(), String> {
    if !xianyu_core::remote::cache::is_remote_uri(&remote_uri) {
        return Ok(());
    }
    let db_conn = std::sync::Arc::new(std::sync::Mutex::new(open_conn(&db_path)?));
    xianyu_core::remote::cache::ensure_cached_path(
        std::path::Path::new(&cache_root),
        db_conn,
        &remote_uri,
    )
    .await
    .map(|_| ())
    .map_err(String::from)
}

/// 列出远程源指定目录下的条目（返回 [`RemoteFileEntry[]`] JSON）。
pub async fn list_remote_directory(
    db_path: String,
    source_id: String,
    path: String,
) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    let source = xianyu_core::remote::repository::get_source(&conn, &source_id)?;
    let entries = xianyu_core::remote::webdav::list_directory(
        xianyu_core::remote::webdav::shared_client().map_err(String::from)?,
        &source,
        &path,
    )
    .await?;
    serde_json::to_string(&entries).map_err(|e| e.to_string())
}

/// 将 ExoPlayer 不支持的音频转换为可播放的缓存文件（远程源 `remote://` 自动先下载缓存）。
/// 处理范围：APE/WV → 解码 WAV；AIFF → 解码 WAV；QMC 加密 → 解密为内部格式。
/// 其余格式原样返回源路径。
/// 返回 JSON：{path: 可播放路径, decodedNow: 本次是否实际执行转换}。
pub async fn transcode_audio_to_wav(
    db_path: String,
    cache_root: String,
    src_path: String,
) -> Result<String, String> {
    let outcome = xianyu_core::player::transcode::transcode_to_wav(
        &db_path,
        std::path::Path::new(&cache_root),
        &src_path,
    )
    .await?;
    serde_json::to_string(&outcome).map_err(|e| e.to_string())
}

// =========================================================================
// 下载工具链（对齐桌面端 probe_url_size / write_text / fetch_image /
// embed_metadata / finalize_extras）
// =========================================================================

/// 用 `Range: bytes=0-0` 探测直链文件大小（返回 [`ProbeUrlInfo`] JSON）。
pub async fn probe_url_size(url: String) -> Result<String, String> {
    let info = xianyu_core::toolbox::probe_url_size(url).await?;
    serde_json::to_string(&info).map_err(|e| e.to_string())
}

/// 写入文本文件（自动创建父目录），返回目标路径。
pub async fn write_text_file(content: String, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::write_text_file(content, dest_path)
        .await
        .map_err(String::from)
}

/// 下载图片二进制（绕过 WebView CORS），返回 `{"data":String,"mime":String}` JSON（data 为 base64）。
pub async fn fetch_image_bytes(url: String) -> Result<String, String> {
    let img = xianyu_core::toolbox::fetch_image_bytes(url).await?;
    serde_json::to_string(&img).map_err(|e| e.to_string())
}

/// 将歌曲元数据写入音频文件 tag。`request_json` 为 [`EmbedMetadataRequest`] 的 camelCase JSON。
pub async fn embed_audio_metadata(request_json: String) -> Result<(), String> {
    let request: xianyu_core::music::tags::EmbedMetadataRequest =
        serde_json::from_str(&request_json).map_err(|e| e.to_string())?;
    xianyu_core::toolbox::embed_audio_metadata(request)
        .await
        .map_err(String::from)
}

// =========================================================================
// 曲库 / 文件 / 下载管理补齐（对齐桌面端 library/files/toolbox）
// =========================================================================

/// 删除音乐文件（真删，不回收）。
pub fn delete_music_file(path: String) -> Result<(), String> {
    xianyu_core::music::files::delete_music_file(path).map_err(String::from)
}

/// 从最近播放历史与统计中批量移除歌曲。
pub fn remove_songs_from_history_and_statistics(
    db_path: String,
    song_paths: Vec<String>,
) -> Result<(), String> {
    let mut conn = open_conn(&db_path)?;
    xianyu_core::statistics::remove_songs_from_history_and_statistics(&mut conn, song_paths)
        .map_err(String::from)
}

/// 解析下载目标路径：目录 + 文件名，`overwrite_existing` 为 false 时自动追加 `(1)`/`(2)` 避免冲突。
pub fn resolve_download_path(
    directory: String,
    file_name: String,
    overwrite_existing: bool,
) -> Result<String, String> {
    xianyu_core::toolbox::resolve_download_path(directory, file_name, overwrite_existing)
        .map_err(String::from)
}

/// 按命名风格构建下载文件基名（不含扩展名）。
pub fn build_download_basename(
    title: String,
    artist: String,
    album: String,
    file_name_style: String,
) -> String {
    xianyu_core::toolbox::build_download_basename(title, artist, album, file_name_style)
}

/// 写入原始下载字节到目标路径（创建父目录），返回目标路径。
pub async fn save_download_bytes(data: Vec<u8>, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::save_download_bytes(data, dest_path)
        .await
        .map_err(String::from)
}

/// 保存下载歌词文本到目标路径（创建父目录），返回目标路径。
pub async fn save_download_lyrics(content: String, dest_path: String) -> Result<String, String> {
    xianyu_core::toolbox::save_download_lyrics(content, dest_path)
        .await
        .map_err(String::from)
}

// =========================================================================
// 流缓存增强（对齐桌面端 get_stream_cache_info/is_stream_cached/
// copy_stream_cache/wait_stream_complete）
// =========================================================================

/// 等待某个 URL 缓存下载完成（超时秒数），完成返回 true。
pub async fn wait_stream_complete(url: String, timeout_secs: u64) -> bool {
    tokio::task::spawn_blocking(move || {
        xianyu_core::player::stream_cache::wait_url_complete(&url, timeout_secs)
    })
    .await
    .unwrap_or(false)
}

// =========================================================================
// 流缓存代理伺服（移动端 AudioProxyServer 对齐桌面端在线播放磁盘缓存）
// =========================================================================

/// 设置流缓存持久化目录。须在首次触碰流缓存前调用
/// （默认 temp_dir 在 Android 不可持久，对齐桌面端 set_stream_cache_dir）。
pub fn set_stream_cache_dir(path: String) {
    xianyu_core::player::stream_cache::set_cache_dir_override(path);
}

/// 查询 URL 缓存状态，返回 JSON：
/// `{"exists":bool,"complete":bool,"failed":bool,"downloaded":u64,"total":u64|null}`。
pub fn stream_cache_url_status(url: String) -> String {
    let s = xianyu_core::player::stream_cache::url_cache_status(&url);
    serde_json::json!({
        "exists": s.exists,
        "complete": s.complete,
        "failed": s.failed,
        "downloaded": s.downloaded_bytes,
        "total": s.total_bytes,
    })
    .to_string()
}

/// 启动/复用该 URL 的流式下载（代理预热缓存写入）。
/// `headers` 为 JSON 对象字符串（上游请求头，含 Referer/Cookie/UA 等）。
pub fn stream_cache_begin_url_download(url: String, headers: String) -> Result<(), String> {
    let map: std::collections::HashMap<String, String> =
        serde_json::from_str(&headers).unwrap_or_default();
    xianyu_core::player::stream_cache::begin_url_download(&url, &map).map_err(String::from)
}

/// 按区间读取缓存内容（阻塞至该区间有数据或下载结束）。
/// 返回空字节串表示 EOF（完成/失败/无缓存）。
pub async fn stream_cache_read_url(
    url: String,
    offset: u64,
    max_len: u32,
) -> Result<Vec<u8>, String> {
    tokio::task::spawn_blocking(move || {
        xianyu_core::player::stream_cache::read_url_range(&url, offset, max_len)
    })
    .await
    .map_err(|e| format!("读取流缓存失败: {}", e))
}

// =========================================================================
// MV 频谱对齐（对齐桌面端 mvAutoSync.ts 能量包络互相关）
// =========================================================================

/// MV 频谱对齐分析：用歌曲音频与 MV 音轨的能量包络互相关估计时间偏移。
///
/// - `mv_path`：MV 文件路径（通常是下载到缓存的 360P mp4）
/// - `song_path`：歌曲音频文件路径（本地文件或缓存文件）
///
/// 语义：lag > 0 表示 `mv[t + lag] ↔ song[t]`，即 `videoPos = audioPos + offsetMs`。
/// 返回 JSON：`{"ok":true,"offsetMs":i64,"confidence":f64,"trustworthy":bool}`；
/// 解码失败等场景返回 `{"ok":false,"reason":"..."}`（调用方回退 offset=0）。
pub fn analyze_mv_sync(mv_path: String, song_path: String) -> String {
    let result = xianyu_core::player::mv_sync::analyze(
        std::path::Path::new(&mv_path),
        std::path::Path::new(&song_path),
    );
    match result {
        Ok((offset_sec, confidence)) => serde_json::json!({
            "ok": true,
            "offsetMs": (offset_sec * 1000.0).round() as i64,
            "confidence": (confidence * 1000.0).round() / 1000.0,
            "trustworthy": xianyu_core::player::mv_sync::is_trustworthy(offset_sec, confidence),
        })
        .to_string(),
        Err(reason) => serde_json::json!({ "ok": false, "reason": reason }).to_string(),
    }
}

/// MV 局部频谱对齐：取歌曲在 `song_pos_sec` 位置附近一段音频窗，在 MV 音轨的
/// 「前/中/后相对位置对应带」内滑窗做能量包络互相关，估计「当前歌曲位置 → 对应
/// MV 位置」的偏移。
///
/// 针对「MV 加了片头/花絮」这种与歌曲开篇不一致的情况，比全局互相关更鲁棒；
/// 相对位置模糊带同时杜绝「歌曲开头误配到 MV 尾部高潮」的跨区伪峰。
/// - `song_pos_sec`：歌曲当前播放位置（秒）。
/// - `window_sec`：参与匹配的歌曲窗时长（秒，建议 15s）。
/// - `song_dur_sec`：歌曲总时长（秒）；≤0 或非有限值时退化为全 MV 轴搜索。
///
/// 返回 JSON：`{"ok":true,"offsetMs":i64,"mvPosMs":i64,"confidence":f64,"trustworthy":bool}`，
/// 其中 `offsetMs`（= `videoPos - audioPos`，沿用全局语义）与 `mvPosMs`（当前歌曲
/// 位置对应的 MV 位置）二者取一即可。失败返回 `{"ok":false,"reason":"..."}`。
pub fn analyze_mv_sync_local(
    mv_path: String,
    song_path: String,
    song_pos_sec: f64,
    window_sec: f64,
    song_dur_sec: f64,
) -> String {
    let result = xianyu_core::player::mv_sync::analyze_local(
        std::path::Path::new(&mv_path),
        std::path::Path::new(&song_path),
        song_pos_sec,
        window_sec,
        song_dur_sec,
    );
    match result {
        Ok((lag_sec, confidence)) => serde_json::json!({
            "ok": true,
            "offsetMs": (lag_sec * 1000.0).round() as i64,
            "mvPosMs": ((lag_sec + song_pos_sec) * 1000.0).round() as i64,
            "confidence": (confidence * 1000.0).round() / 1000.0,
            "trustworthy": xianyu_core::player::mv_sync::is_local_trustworthy(lag_sec, confidence),
        })
        .to_string(),
        Err(reason) => serde_json::json!({ "ok": false, "reason": reason }).to_string(),
    }
}

// =========================================================================
// 响度目标设置（对齐桌面端 update_loudness_settings）
// =========================================================================

/// 清零本地累计 + 每日听歌统计（服务端后台清零后下发）。
pub fn stats_clear_listen_stats(db_path: String) -> Result<(), String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::statistics::clear_listen_stats(&conn).map_err(String::from)
}

// =========================================================================
// 插件引擎会话增强（对齐桌面端 store_import / cookie_header_for_domain /
// store_snapshot）
// =========================================================================

/// 导入插件引擎店铺会话（cookie + storage）。默认仅补缺不覆盖；payload 可选
/// `overwriteCookies: true` 时改为覆盖式写入 cookie（用户变量显式同步场景）。
pub async fn plugin_engine_store_import(
    data_dir: String,
    payload_json: String,
) -> Result<(), String> {
    #[derive(serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct StoreImportPayload {
        cookies: std::collections::HashMap<String, xianyu_core::plugin_host::CookieEntry>,
        storage: std::collections::HashMap<String, String>,
        #[serde(default)]
        overwrite_cookies: bool,
    }
    let payload: StoreImportPayload =
        serde_json::from_str(&payload_json).map_err(|e| e.to_string())?;
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    if payload.overwrite_cookies {
        engine.store().upsert_cookies(payload.cookies);
        engine
            .store()
            .import_local(std::collections::HashMap::new(), payload.storage);
    } else {
        engine
            .store()
            .import_local(payload.cookies, payload.storage);
    }
    Ok(())
}

/// 获取某个域名的 cookie header（分号分隔的 `name=value` 字符串）。
pub async fn plugin_engine_cookie_header_for_domain(
    data_dir: String,
    domain: String,
) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    Ok(engine.store().cookie_header_for_domain(&domain))
}

/// 获取插件引擎会话快照，返回 `{"cookies":..., "storage":...}` JSON。
pub async fn plugin_engine_store_snapshot(data_dir: String) -> Result<String, String> {
    let engine = xianyu_core::plugin_host::global_engine(&data_dir);
    let result = serde_json::json!({
        "cookies": engine.store().cookie_snapshot(),
        "storage": engine.store().storage_snapshot(),
    });
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

// =========================================================================
// DLNA 双向投屏（发送端 DMC + 接收端 DMR）
// =========================================================================
// 约定沿用本文件：复合类型走 JSON 字符串（serde camelCase / core 默认字段名）。

use xianyu_core::dlna::{DlnaCore, TransportState};

/// 搜索局域网 DLNA 渲染器，返回 `Vec<DlnaDevice>` JSON。
pub async fn dlna_search_devices(timeout_ms: u64) -> Result<String, String> {
    let devices = DlnaCore::shared().search_devices(timeout_ms).await;
    serde_json::to_string(&devices).map_err(|e| e.to_string())
}

/// 投递媒体到渲染器（SetAVTransportURI），返回 `CastMediaInfo` JSON（含续投 token）。
pub async fn dlna_cast_set_uri(
    device_json: String,
    media_json: String,
    cover_json: Option<String>,
    title: String,
    artist: String,
    album: String,
    duration_ms: u64,
) -> Result<String, String> {
    let device = xianyu_core::dlna::types::parse_device(&device_json)?;
    let media = xianyu_core::dlna::types::parse_media(&media_json)?;
    let cover = match cover_json {
        Some(s) => Some(xianyu_core::dlna::types::parse_media(&s)?),
        None => None,
    };
    let info = DlnaCore::shared()
        .cast_set_uri(
            &device,
            media,
            cover,
            None,
            &title,
            &artist,
            &album,
            duration_ms,
        )
        .await?;
    serde_json::to_string(&info).map_err(|e| e.to_string())
}

pub async fn dlna_cast_play(device_json: String) -> Result<(), String> {
    DlnaCore::shared()
        .cast_play(&xianyu_core::dlna::types::parse_device(&device_json)?)
        .await
        .map_err(String::from)
}

pub async fn dlna_cast_pause(device_json: String) -> Result<(), String> {
    DlnaCore::shared()
        .cast_pause(&xianyu_core::dlna::types::parse_device(&device_json)?)
        .await
        .map_err(String::from)
}

pub async fn dlna_cast_stop(device_json: String) -> Result<(), String> {
    DlnaCore::shared()
        .cast_stop(&xianyu_core::dlna::types::parse_device(&device_json)?)
        .await
        .map_err(String::from)
}

pub async fn dlna_cast_seek(device_json: String, secs: f64) -> Result<(), String> {
    DlnaCore::shared()
        .cast_seek(&xianyu_core::dlna::types::parse_device(&device_json)?, secs)
        .await
        .map_err(String::from)
}

pub async fn dlna_cast_set_volume(device_json: String, percent: u8) -> Result<(), String> {
    DlnaCore::shared()
        .cast_set_volume(
            &xianyu_core::dlna::types::parse_device(&device_json)?,
            percent,
        )
        .await
        .map_err(String::from)
}

/// 查询渲染器传输状态，返回 `CastTransportState` JSON。
pub async fn dlna_cast_get_state(device_json: String) -> Result<String, String> {
    let state = DlnaCore::shared()
        .cast_get_state(&xianyu_core::dlna::types::parse_device(&device_json)?)
        .await?;
    serde_json::to_string(&state).map_err(|e| e.to_string())
}

/// TTL 续投：热替换 token 上游（电视不断流）。
pub fn dlna_update_media_token(token: String, payload_json: String) -> Result<bool, String> {
    let payload = xianyu_core::dlna::types::parse_media(&payload_json)?;
    Ok(DlnaCore::shared().update_media_token(&token, payload))
}

/// 启用本机渲染器（SSDP 广播 + SOAP 端点），返回实际端口。
pub async fn dlna_enable_renderer(friendly_name: String, udn: String) -> Result<u16, String> {
    // 宿主传入的 UDN 可能自带 "uuid:" 前缀，协议层统一裸 UUID，避免 uuid:uuid: 双前缀
    let udn = udn.trim().trim_start_matches("uuid:").to_string();
    DlnaCore::shared()
        .enable_renderer(
            xianyu_core::dlna::RendererConfig { friendly_name, udn },
            xianyu_core::dlna::bridge::host(),
        )
        .await
        .map_err(String::from)
}

pub async fn dlna_disable_renderer() -> Result<(), String> {
    DlnaCore::shared().disable_renderer().await;
    xianyu_core::dlna::bridge::reset_playback();
    Ok(())
}

/// 长轮询下一条 DMR 指令（超时返回 None），返回 `DmrCommand` JSON。
pub async fn dlna_dmr_next_command(timeout_ms: u64) -> Option<String> {
    let cmd = DlnaCore::shared().dmr_next_command(timeout_ms).await?;
    serde_json::to_string(&cmd).ok()
}

/// Dart 侧上报播放快照（供 DMR SOAP 状态应答）。
///
/// `state` ∈ "playing" / "paused" / "stopped" / "no_media" / "transitioning"。
pub fn dlna_dmr_report_playback(
    state: String,
    position_secs: f64,
    duration_secs: f64,
    volume_percent: u8,
    muted: bool,
) {
    let state = match state.as_str() {
        "playing" => TransportState::Playing,
        "paused" => TransportState::PausedPlayback,
        "stopped" => TransportState::Stopped,
        "transitioning" => TransportState::Transitioning,
        _ => TransportState::NoMedia,
    };
    xianyu_core::dlna::bridge::report_playback(
        state,
        position_secs,
        duration_secs,
        volume_percent,
        muted,
    );
}

// =========================================================================
// 无损音频格式转换（纯 Rust，无需 FFmpeg）
// =========================================================================

/// 批量音频格式转换入口。
/// `options_json` 格式：`{"targetFormat":"wav"|"flac", "sampleRate": null|u32}`
/// 返回 `ConvertResult[]` JSON，每项含 inputPath / outputPath / success / error / durationSecs。
pub async fn convert_audio_batch(
    input_paths: Vec<String>,
    out_dir: String,
    options_json: String,
) -> Result<String, String> {
    let opts: xianyu_core::audio_convert::ConvertOptions =
        serde_json::from_str(&options_json).map_err(|e| format!("options 解析失败：{e}"))?;
    let results = xianyu_core::audio_convert::convert_audio(input_paths, out_dir, opts).await;
    serde_json::to_string(&results).map_err(|e| e.to_string())
}

/// 单文件音频剪辑（时间段截取 + 重编码）。
/// `options_json` 格式：`{"targetFormat":"wav"|"flac"|"mp3","sampleRate":null|u32,
/// "startSecs":f64,"endSecs":f64,"keepCover":bool,"keepLyrics":bool,"outStem":null|String}`
/// 返回单个 `ConvertResult` JSON。
pub async fn trim_audio(
    input_path: String,
    out_dir: String,
    options_json: String,
) -> Result<String, String> {
    let opts: xianyu_core::audio_convert::TrimOptions =
        serde_json::from_str(&options_json).map_err(|e| format!("options 解析失败：{e}"))?;
    let result = xianyu_core::audio_convert::trim_audio(input_path, out_dir, opts).await;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 探测音频时长（秒）。容器/头信息可估算时直接返回，否则完整解码统计。
pub async fn audio_probe_duration(path: String) -> Result<f64, String> {
    xianyu_core::audio_convert::audio_probe_duration(path)
        .await
        .map_err(String::from)
}

// =========================================================================
// 网盘业务代理（十盘统一入口，移植自 Server handlers/cloud）
// =========================================================================

/// 网盘业务代理（十盘统一入口）。`req_json` 为 {provider, op, cred, params} JSON；
/// 返回 {result, rotated_cred?} 的 JSON；业务失败 Err(中文文案)。
pub async fn cloud_proxy(req_json: String) -> Result<String, String> {
    let req = xianyu_core::cloud::types::CloudReq::parse(&req_json).map_err(|(_, m)| m)?;
    xianyu_core::cloud::dispatch(req)
        .await
        .map_err(|(_, m)| m)
        .and_then(|v| serde_json::to_string(&v).map_err(|e| e.to_string()))
}

// =========================================================================
// 网盘内嵌元数据头部预探（自桌面端 cloud_meta 移植：列表期封面/歌词/时长预取）
// =========================================================================

/// 读取本地元数据索引（data_dir/cloud_meta_index.json）。
/// 返回 {cloudPath: {cloudPath,url?,lyricsRaw?,coverPath?,durationSecs?}} JSON，
/// 无索引返回 "{}"。
pub fn cloud_meta_load_index(data_dir: String) -> Result<String, String> {
    let map = xianyu_core::music::cloud_meta::load_index(std::path::Path::new(&data_dir));
    serde_json::to_string(&map).map_err(|e| format!("索引序列化失败: {e}"))
}

/// 头部元数据预探：Range 拉头 2MB 渐进解析内嵌封面/歌词/时长，成功返回
/// payload JSON（coverPath 为落盘封面绝对路径），失败 Err(简短原因)。
/// 索引命中时不碰网络直接返回；封面/索引由本端落盘。
///
/// - `cache_root`：封面缓存根目录（调用方传 coverCacheRoot，封面落在其
///   covers 子目录，与本地曲库封面同一缓存体系）
/// - `headers_json`：直链请求头（JSON object，空串走默认 UA）
/// - `duration_hint_secs`：已知时长提示（播放器实测值，0 表示未知）
pub async fn cloud_meta_probe_head(
    data_dir: String,
    cache_root: String,
    url: String,
    headers_json: String,
    cloud_path: String,
    duration_hint_secs: i64,
) -> Result<String, String> {
    let headers = xianyu_core::music::cloud_meta::parse_headers_json(&headers_json)?;
    let covers_dir =
        xianyu_core::music::covers::get_cover_cache_dir(std::path::Path::new(&cache_root));
    let payload = xianyu_core::music::cloud_meta::probe_head(
        std::path::Path::new(&data_dir),
        &covers_dir,
        &url,
        headers.as_ref(),
        &cloud_path,
        duration_hint_secs.max(0) as u32,
    )
    .await?;
    serde_json::to_string(&payload).map_err(|e| format!("payload 序列化失败: {e}"))
}

// =========================================================================
// 音质档位 / 歌单链接规范化（Core music/quality + music/playlist_link 单点化，
// 对齐 3860a42；Dart 侧 plugin_engine_quality / plugin_catalog 消费）
// =========================================================================

/// 歌单链接规范化结果（对齐 Core [`NormalizedSheetLink`]）。
#[derive(Debug, Clone, serde::Serialize)]
pub struct NormalizedSheetLink {
    /// 平台标识：pure_id/netease/kugou/kuwo/qq/qishui/douyin/unknown。
    pub platform: String,
    /// 提取出的纯歌单 ID。
    pub id: String,
}

/// 判断输入是否像歌单分享链接或纯数字歌单 ID（对齐 Dart `looksLikeSheetLinkOrId`）。
pub fn looks_like_sheet_link_or_id(keyword: String) -> bool {
    xianyu_core::music::playlist_link::looks_like_sheet_link_or_id(&keyword)
}

/// 从链接类输入提取纯歌单 ID。未提取到（含非链接关键词）返回 None，
/// 调用方应原样透传输入；纯数字 ID 透传为 platform="pure_id"。
pub fn normalize_sheet_link_keyword(input: String) -> Option<NormalizedSheetLink> {
    xianyu_core::music::playlist_link::normalize_sheet_link_keyword(&input).map(|n| {
        NormalizedSheetLink {
            platform: n.platform.as_str().to_string(),
            id: n.id,
        }
    })
}

/// 音质键规范化：trim + 小写 + 去空白 + `-`→`_`，再查梯子/别名。未识别返回 None。
pub fn normalize_quality_key(raw: String) -> Option<String> {
    xianyu_core::music::quality::normalize_quality_key(&raw).map(|s| s.to_string())
}

/// 生成插件原生音质尝试序列。
/// `policy` ∈ "lower"/"higher"/"pause"（未知按 lower）；
/// `declared_keys` 为插件声明键数组（空则按相邻档位补齐规则处理）。
pub fn quality_candidates(
    preferred: String,
    policy: String,
    declared_keys: Vec<String>,
) -> Vec<String> {
    let p = xianyu_core::music::quality::QualityFallbackPolicy::parse(&policy);
    let keys: Vec<&str> = declared_keys.iter().map(|s| s.as_str()).collect();
    xianyu_core::music::quality::quality_candidates(&preferred, p, &keys)
}

/// Baka 插件 legacy 音质降级映射：mgg/128k→low，192k→standard，320k→high，
/// flac 及以上→super；未知键返回 None。
pub fn baka_to_mf_quality(q: String) -> Option<String> {
    xianyu_core::music::quality::baka_to_mf_quality(&q).map(|s| s.to_string())
}

/// 内部规范键 → 插件字符串：`mgg` → `96k`，其余原样。
pub fn quality_key_to_plugin_string(key: String) -> String {
    xianyu_core::music::quality::quality_key_to_plugin_string(&key).to_string()
}

/// 是否无损及以上（梯子中位于 `flac` 及之后）。
pub fn is_lossless(key: String) -> bool {
    xianyu_core::music::quality::is_lossless(&key)
}

/// 音质别名条目（非规范键 → 梯子规范键）。
#[derive(Debug, Clone, serde::Serialize)]
pub struct QualityAlias {
    pub from: String,
    pub to: String,
}

/// 音质别名表（按 Core 表内顺序返回），供 Dart 侧缓存。
pub fn quality_aliases() -> Vec<QualityAlias> {
    xianyu_core::music::quality::quality_aliases()
        .iter()
        .map(|(k, v)| QualityAlias {
            from: k.to_string(),
            to: v.to_string(),
        })
        .collect()
}

/// 音质梯子（从低到高，14 档，mgg…master）。
pub fn quality_ladder() -> Vec<String> {
    xianyu_core::music::quality::quality_ladder()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

// =========================================================================
// 分享链接识别 / URL 抽取 / 版本比较（Core cloud/parser + music/playlist_link
// + version 单点化，对齐 e889f9e；Dart 侧 share_link_parser / plugin_catalog
// / plugin_updates 消费）
// =========================================================================

/// 分享链接归属识别（Core cloud::parser::parse_share_url）。
/// 返回 `{providerId, shareId, passcode, url}` JSON（camelCase）；
/// 未识别返回 None。
pub fn parse_share_link(url: String) -> Option<ShareLinkInfoJson> {
    xianyu_core::cloud::parser::parse_share_url(&url).map(|i| ShareLinkInfoJson {
        provider_id: i.provider_id.to_string(),
        share_id: i.share_id,
        passcode: i.passcode,
        url: i.url,
    })
}

/// 分享链接识别结果（对齐 Core [`ShareLinkInfo`]，camelCase JSON）。
#[derive(Debug, Clone, serde::Serialize)]
pub struct ShareLinkInfoJson {
    /// 盘标识：baidu/aliyun/quark/uc/ecloud189/mobile139/thunder/pan123/
    /// pikpak/lanzou/weiyun。
    pub provider_id: String,
    /// 各盘分享标识（surl / pwd_id / shareCode…）。
    pub share_id: String,
    /// 提取码（无则 null）。
    pub passcode: Option<String>,
    /// trim 后的原始 URL。
    pub url: String,
}

/// 从混合文本中抽取第一条 URL（Core music::playlist_link::extract_first_url，
/// 照搬桌面 URL_EXTRACTOR 字符排除集）。无 URL 返回 None。
pub fn extract_first_url(text: String) -> Option<String> {
    xianyu_core::music::playlist_link::extract_first_url(&text)
}

// =========================================================================
// v2 歌单同步 ops 应用 + MusicFree 原生音质候选（Core music/playlist_sync_ops
// + music/quality 单点化，对齐 c91c401；Dart 侧 playlist_sync_ops /
// plugin_engine_quality 消费）
// =========================================================================

/// 应用 v2 歌单同步 ops（Core music::playlist_sync_ops::apply_sync_ops，
/// 语义对齐桌面 playlistOpsApply.ts；契约见 Core 模块文档注释）。
///
/// - `state_json`：客户端歌单状态快照 JSON（playlists 必需；library/cloudKeep/
///   pendingDeleted 可选，缺省视为空曲库/空墓碑集）
/// - `ops_json`：Server 下发增量 ops 数组 JSON（create_playlist / add_songs /
///   remove_songs / update_playlist_meta，未知 type 忽略）
///
/// 返回 ApplyResult 的 camelCase JSON
/// `{newState, createdPlaylists, mergedPlaylists, addedSongs, removedSongs, extraSongs}`；
/// 入参非法或 Core 应用失败返回 None（Dart 侧回退本地实现）。
pub fn apply_sync_ops(state_json: String, ops_json: String) -> Option<String> {
    let state: serde_json::Value = serde_json::from_str(&state_json).ok()?;
    let ops: serde_json::Value = serde_json::from_str(&ops_json).ok()?;
    let result = xianyu_core::music::playlist_sync_ops::apply_sync_ops(&state, &ops).ok()?;
    let out = serde_json::json!({
        "newState": result.new_state,
        "createdPlaylists": result.created_playlists,
        "mergedPlaylists": result.merged_playlists,
        "addedSongs": result.added_songs,
        "removedSongs": result.removed_songs,
        "extraSongs": result.extra_songs,
    });
    serde_json::to_string(&out).ok()
}

/// 生成 MusicFree 插件原生音质尝试序列（Core music::quality::mf_native_candidates）。
/// `policy` ∈ "lower"/"higher"/"pause"（未知按 lower）；无损档位后插入 super；
/// `declared_keys` 非空时候选先归一再比对声明键，空则取首个候选。
pub fn mf_native_candidates(
    preferred: String,
    policy: String,
    declared_keys: Vec<String>,
) -> Vec<String> {
    let p = xianyu_core::music::quality::QualityFallbackPolicy::parse(&policy);
    let keys: Vec<&str> = declared_keys.iter().map(|s| s.as_str()).collect();
    xianyu_core::music::quality::mf_native_candidates(&preferred, p, &keys)
}

/// 版本号比较（Core version::compare_versions，桌面 pluginUpdateVersion 语义）。
/// 返回 -1/0/1：a<b / a==b / a>b；prerelease（字母 token）< stable。
pub fn compare_versions(a: String, b: String) -> i32 {
    match xianyu_core::version::compare_versions(&a, &b) {
        std::cmp::Ordering::Less => -1,
        std::cmp::Ordering::Equal => 0,
        std::cmp::Ordering::Greater => 1,
    }
}

// =========================================================================
// 推荐解析 / 设置分节 LWW / 失效重绑定 / 登录加密 / 网盘文件名 / MF 脚本字段
// / 插件错误正则（Core ed3a3c7 单点化，对齐 Watch fad54fe 口径；Dart 侧消费：
// daily_recommend / sync_provider.settings / favorites+playlist reconcile /
// http_login_support / cloud_filename / plugin_engine_* / plugin_updates）
// =========================================================================

/// 解析每日推荐算法 DSL（Core `music::recommend::parse_dsl`，对齐 Mobile
/// `daily_recommend.dart fromJson` 语义：queries trim 滤空、weight>0 过滤、
/// 空策略报错、top_artist_names 取 3）。
/// 入参为服务端下发的算法 JSON 字符串；解析成功返回归一化结果 JSON 字符串
/// （date/daily_seed/target_count/strategies/exclusions/top_artist_names），
/// JSON 非法或策略过滤后为空返回 None（Dart 端回退本地解析）。
#[frb(sync)]
pub fn parse_recommend_dsl(json: String) -> Option<String> {
    let value: serde_json::Value = serde_json::from_str(&json).ok()?;
    let parsed = xianyu_core::music::recommend::parse_dsl(&value).ok()?;
    let payload = serde_json::json!({
        "date": parsed.date,
        "daily_seed": parsed.daily_seed,
        "target_count": parsed.target_count,
        "strategies": parsed
            .strategies
            .iter()
            .map(|s| serde_json::json!({
                "id": s.id,
                "type": s.strategy_type,
                "weight": s.weight,
                "queries": s.queries,
                "reason": s.reason,
            }))
            .collect::<Vec<_>>(),
        "exclusions": parsed
            .exclusions
            .iter()
            .map(|e| serde_json::json!({"title": e.title, "artist": e.artist}))
            .collect::<Vec<_>>(),
        "top_artist_names": parsed.top_artist_names,
    });
    serde_json::to_string(&payload).ok()
}

/// 设置分节 LWW 合并（Core `settings_sync::merge_settings_by_section`，语义
/// 对齐桌面 `settingsSync.ts`）。JSON 串约定：
/// - `local_ts_json` / `cloud_ts_json`：`{ 分节: 毫秒 }` 时间戳账本；
/// - `local_payload_json` / `cloud_payload_json`：两端设置分节载荷；
/// - `section_keys`：参与同步的分节键集合（Mobile 由 account_api.dart
///   `settingsToSyncMap` 的键集传入）。
/// 返回 `{merged, cloudWonKeys, localWonKeys, mergedTs}` JSON；任一入参 JSON
/// 非法返回 None（Dart 端回退本地实现）。时间戳缺失按 0 处理的语义留在
/// Dart 流程层补齐（云端账本缺失分节回退整包 uploaded_at 后再传入）。
#[frb(sync)]
pub fn merge_settings_by_section(
    local_ts_json: String,
    cloud_ts_json: String,
    local_payload_json: String,
    cloud_payload_json: String,
    section_keys: Vec<String>,
) -> Option<String> {
    let local_ts: serde_json::Value = serde_json::from_str(&local_ts_json).ok()?;
    let cloud_ts: serde_json::Value = serde_json::from_str(&cloud_ts_json).ok()?;
    let local_payload: serde_json::Value = serde_json::from_str(&local_payload_json).ok()?;
    let cloud_payload: serde_json::Value = serde_json::from_str(&cloud_payload_json).ok()?;
    let keys: Vec<&str> = section_keys.iter().map(|s| s.as_str()).collect();
    let r = xianyu_core::settings_sync::merge_settings_by_section(
        &local_ts,
        &cloud_ts,
        &local_payload,
        &cloud_payload,
        &keys,
    );
    let out = serde_json::json!({
        "merged": r.merged,
        "cloudWonKeys": r.cloud_won_keys,
        "localWonKeys": r.local_won_keys,
        "mergedTs": r.merged_ts,
    });
    serde_json::to_string(&out).ok()
}

/// 失效条目重绑定匹配（Core `rebind_match::rebind_pick`，对齐 Mobile
/// favorites/playlist 两份 reconcileWithLibrary 内的「曲名一致 + 时长±2s +
/// 歌手互含加分」算法）。`library_json` 为曲库候选快照 JSON 数组（一次序列化
/// 整批共用）；`fields = [标题字段名, 歌手字段名, 时长毫秒字段名]`。
/// 返回命中下标；无命中返回 None；`library_json` 非法返回 None（Dart 端回退
/// 本地实现）。
#[frb(sync)]
pub fn rebind_pick(
    title: String,
    artist: String,
    duration_ms: Option<i64>,
    library_json: String,
    fields: Vec<String>,
) -> Option<usize> {
    let library: Vec<serde_json::Value> = serde_json::from_str(&library_json).ok()?;
    let tk = fields.get(0)?.as_str();
    let ak = fields.get(1)?.as_str();
    let dk = fields.get(2)?.as_str();
    xianyu_core::rebind_match::rebind_pick(&title, &artist, duration_ms, &library, (tk, ak, dk))
}

/// 天翼 logbox RSA 公钥加密（PKCS#1 v1.5，hex 输出；Core
/// `cloud::auth_crypto::rsa_pkcs1_encrypt_hex`）。公钥参数非法/明文过长时
/// Err（Dart 端回退 pointycastle 实现）。
#[frb(sync)]
pub fn rsa_pkcs1_encrypt_hex(
    plain: String,
    modulus_hex: String,
    exponent_hex: String,
) -> Result<String, String> {
    xianyu_core::cloud::auth_crypto::rsa_pkcs1_encrypt_hex(&plain, &modulus_hex, &exponent_hex)
        .map_err(String::from)
}

/// RSA PKCS#1 v1.5 加密（base64 输出，139 mcloud-skey 用）。
#[frb(sync)]
pub fn rsa_pkcs1_encrypt_b64(
    plain: String,
    modulus_hex: String,
    exponent_hex: String,
) -> Result<String, String> {
    xianyu_core::cloud::auth_crypto::rsa_pkcs1_encrypt_b64(&plain, &modulus_hex, &exponent_hex)
        .map_err(String::from)
}

/// AES-128-ECB PKCS#7 加密（base64 输出，139 encryptMsg 用；key 为 UTF-8
/// 字符串，长度非 16/24/32 时 Err）。
#[frb(sync)]
pub fn aes_ecb_pkcs7_encrypt_b64(plain: String, key: String) -> Result<String, String> {
    xianyu_core::cloud::auth_crypto::aes_ecb_pkcs7_encrypt_b64(&plain, &key).map_err(String::from)
}

/// SPKI 公钥解析结果（hex 模数与指数）。
#[derive(Debug, Clone, serde::Serialize)]
pub struct SpkiPublicKey {
    pub modulus_hex: String,
    pub exponent_hex: String,
}

/// 解析天翼 encryptConf 返回的 pubKey（base64 X.509 SubjectPublicKeyInfo），
/// 返回 (modulusHex, exponentHex)。非法 DER 返回 None。
/// 不剥离 INTEGER 前导 0x00（与 Dart 原实现一致）。
#[frb(sync)]
pub fn parse_spki_public_key(b64_key: String) -> Option<SpkiPublicKey> {
    xianyu_core::cloud::auth_crypto::parse_spki_public_key(&b64_key).map(|(n, e)| SpkiPublicKey {
        modulus_hex: n,
        exponent_hex: e,
    })
}

/// 网盘音频文件名拆分结果。
#[derive(Debug, Clone, serde::Serialize)]
pub struct CloudFilenamePartsJson {
    pub title: String,
    /// 单段命名（无分隔符）或歌手段无效时为 null。
    pub artist: Option<String>,
    /// 被剔除的音质/来源标签括号原文（本模块扩展，Dart/TS 仅剔除不收集）。
    pub quality_tags: Vec<String>,
}

/// 网盘音频文件名拆分（Core `cloud::cloud_filename::cloud_split_filename`，
/// 对齐 Mobile `cloud_filename.dart parseCloudFileName` 与桌面 cloudFilename.ts）。
#[frb(sync)]
pub fn cloud_split_filename(name: String) -> CloudFilenamePartsJson {
    let p = xianyu_core::cloud::cloud_filename::cloud_split_filename(&name);
    CloudFilenamePartsJson {
        title: p.title,
        artist: p.artist,
        quality_tags: p.quality_tags,
    }
}

/// 提取 MusicFree 插件脚本 version（Core `mf_script`：优先对象属性形态取
/// 最后一个，退回赋值形态取首个；无命中返回 None）。
#[frb(sync)]
pub fn extract_musicfree_version(script: String) -> Option<String> {
    xianyu_core::mf_script::extract_musicfree_version(&script)
}

/// 提取 MusicFree 插件脚本 srcUrl（语义同上）。
#[frb(sync)]
pub fn extract_musicfree_src_url(script: String) -> Option<String> {
    xianyu_core::mf_script::extract_musicfree_src_url(&script)
}

// ---------------- 插件错误识别正则常量（Core plugins::error_patterns） ----------------

/// 音质不支持正则表（三端一致式）。
#[frb(sync)]
pub fn quality_unsupported_patterns() -> Vec<String> {
    xianyu_core::plugins::error_patterns::quality_unsupported_patterns()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

/// 平台级能力缺失正则表。
#[frb(sync)]
pub fn platform_banned_patterns() -> Vec<String> {
    xianyu_core::plugins::error_patterns::platform_banned_patterns()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

/// 能力型报错（平台或档位）正则表。
#[frb(sync)]
pub fn capability_patterns() -> Vec<String> {
    xianyu_core::plugins::error_patterns::capability_patterns()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

/// 鉴权失效熔断正则表（含 Desktop playauth 并集，Mobile 报错不含 playauth
/// 字样，多出的分支为空操作）。
#[frb(sync)]
pub fn auth_fail_patterns() -> Vec<String> {
    xianyu_core::plugins::error_patterns::auth_fail_patterns()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

/// 确定性失败（封 IP / 插件实例缺失）正则表。
#[frb(sync)]
pub fn deterministic_failure_patterns() -> Vec<String> {
    xianyu_core::plugins::error_patterns::deterministic_failure_patterns()
        .iter()
        .map(|s| s.to_string())
        .collect()
}

// =========================================================================
// Core 第六波单点接入（7202283：歌词边界 / sync_song_hash / match_norm /
// media_platform / recommend 端侧批次工具 / validation / cover_url / s2t /
// toolbox::rename::sanitize_filename；Dart 侧消费：lyrics_repository +
// player_page.controls / sync_provider / player_provider + recognize_page +
// daily_recommend 等散点 / media_url / account_dialogs.profile + 邮箱校验 /
// plugin_catalog.utils / i18n / 文件名清洗 5 处工具页）
// =========================================================================

/// 规整歌词行时间边界（Core `music::lyrics::lyric_boundary::normalize_line_boundaries`，
/// 三份 Dart `_normalizeBoundaries` 的单点移植）。`lines_json` 为行数组 JSON，
/// 契约（见 Core 模块文档）：行 `{time_ms: i64 毫秒, end_ms: i64, text?, words?:
/// [{text, start: f64 秒, end: 秒, romaji?}]}`；未知字段原样透传。
/// 入参 JSON 非法返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn normalize_lyric_boundaries(lines_json: String) -> Option<String> {
    let lines: Vec<serde_json::Value> = serde_json::from_str(&lines_json).ok()?;
    let out = xianyu_core::music::lyrics::normalize_line_boundaries(&lines);
    serde_json::to_string(&out).ok()
}

/// path 是否为在线同步路径（Core `music::sync_song_hash::is_online_sync_path`：
/// remote:// / lx:// / plugin:// / http:// / https:// 前缀）。
#[frb(sync)]
pub fn is_online_sync_path(path: String) -> bool {
    xianyu_core::music::sync_song_hash::is_online_sync_path(&path)
}

/// 歌单同步比较键单点（Core `song_diff_key`）：优先校验客户端 song_hash，
/// 非法/不一致时回退重算。`song_json` 非法返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn song_diff_key(song_json: String) -> Option<String> {
    let song: serde_json::Value = serde_json::from_str(&song_json).ok()?;
    Some(xianyu_core::music::sync_song_hash::song_diff_key(&song))
}

/// 强归一（Core `music::match_norm::strong_norm`）：小写 + 删除整段括号内容
/// + 删除空白与常见标点。对齐 player_provider._normSongText 与
/// daily_recommend._normalizeText。
// Core 子模块已升级至 9d48c27：match_norm 内部已改为零正则单遍扫描（消除每次 Regex::new），
// 桥接层直接委托 Core 单一实现，保持唯一真源；Dart 侧仍保留纯 Dart 快路径以避免批量场景逐条跨 FFI。
#[frb(sync)]
pub fn strong_norm(text: String) -> String {
    xianyu_core::music::match_norm::strong_norm(&text)
}

/// 取主唱（Core `first_artist`）：按 `/`、`、`、`,`、`&` 拆分取首段 trim。
#[frb(sync)]
pub fn first_artist(artist: String) -> String {
    xianyu_core::music::match_norm::first_artist(&artist)
}

/// 松归一（Core `loose_norm`）：小写 + 删除空白与常见分隔/标点字符。
#[frb(sync)]
pub fn loose_norm(text: String) -> String {
    xianyu_core::music::match_norm::loose_norm(&text)
}

/// 松匹配（Core `loose_contains`）：松归一相等，或双方 ≥3 字互含；
/// 任一归一后为空 → false（recognize 版语义）。
#[frb(sync)]
pub fn loose_contains(a: String, b: String) -> bool {
    xianyu_core::music::match_norm::loose_contains(&a, &b)
}

/// 简单归一（Core `simple_norm`）：仅 trim + lowercase。
#[frb(sync)]
pub fn simple_norm(text: String) -> String {
    xianyu_core::music::match_norm::simple_norm(&text)
}

/// 播放 URL 清洗（Core `music::media_platform::sanitize_media_url`）：截取
/// 首个 http(s):// 段并剥离尾部脏字符；无 URL 返回空串。
#[frb(sync)]
pub fn sanitize_media_url(url: String) -> String {
    xianyu_core::music::media_platform::sanitize_media_url(&url)
}

/// 播放请求头规整（Core `normalize_media_request_headers`）：按 URL 平台判定
/// 补 Referer/Origin/Accept 缺省。`headers_json` 为现有头对象 JSON（可为 "{}"）；
/// 返回规整后的头对象 JSON 字符串；入参 JSON 非法返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn normalize_media_request_headers(url: String, headers_json: String) -> Option<String> {
    let headers: serde_json::Value = serde_json::from_str(&headers_json).ok()?;
    let out = xianyu_core::music::media_platform::normalize_media_request_headers(&url, &headers);
    serde_json::to_string(&out).ok()
}

/// 本地日期键（Core `recommend::local_date_key`）：`yyyy-MM-dd`（本地时区补零）。
#[frb(sync)]
pub fn local_date_key() -> String {
    xianyu_core::music::recommend::local_date_key()
}

/// `"mm:ss"` → 毫秒（Core `recommend::interval_to_ms`）：不匹配返回 0。
#[frb(sync)]
pub fn interval_to_ms(interval: String) -> i64 {
    xianyu_core::music::recommend::interval_to_ms(&interval)
}

/// 端侧批次种子（Core `recommend::pick_batch_seed`）：`dailySeed + batch*7919`。
#[frb(sync)]
pub fn pick_batch_seed(daily_seed: i64, batch: i64) -> i64 {
    xianyu_core::music::recommend::pick_batch_seed(daily_seed, batch) as i64
}

/// 端侧批次挑选（Core `recommend::shuffle_picked`）：mulberry32 种子 +
/// Fisher-Yates 降序洗牌 + 截断到 `max(1, count)`。`items_json` 为候选数组
/// JSON（元素原样克隆）；入参 JSON 非法返回 None（Dart 端回退本地实现）。
#[frb(sync)]
pub fn recommend_shuffle_picked(items_json: String, seed: i64, count: i64) -> Option<String> {
    let items: Vec<serde_json::Value> = serde_json::from_str(&items_json).ok()?;
    let out =
        xianyu_core::music::recommend::shuffle_picked(&items, seed as u64, count.max(0) as usize);
    serde_json::to_string(&out).ok()
}

/// 推荐排除键（Core `recommend_exclusion_key`）：
/// `strong_norm(title)|strong_norm(first_artist(artist))`。
#[frb(sync)]
pub fn recommend_exclusion_key(title: String, artist: String) -> String {
    xianyu_core::music::recommend::recommend_exclusion_key(&title, &artist)
}

/// 可空语义的去重键（Core `recommend_dedup_key`）：任一归一结果为空 → None。
#[frb(sync)]
pub fn recommend_dedup_key(title: String, artist: String) -> Option<String> {
    xianyu_core::music::recommend::recommend_dedup_key(&title, &artist)
}

/// 邮箱是否合法（Core `validation::is_valid_email`，Server 结构化校验口径）。
#[frb(sync)]
pub fn is_valid_email(email: String) -> bool {
    xianyu_core::validation::is_valid_email(&email)
}

/// 弦予号校验（Core `validate_ciyuanxi_id`）：Ok → None；Err → 错误文案。
#[frb(sync)]
pub fn validate_ciyuanxi_id(id: String) -> Option<String> {
    xianyu_core::validation::validate_ciyuanxi_id(&id)
        .err()
        .map(|s| s.to_string())
}

/// 网易云 picId 加密串（Core `music::cover_url::encrypt_netease_pic_id`）。
#[frb(sync)]
pub fn encrypt_netease_pic_id(pic_id: String) -> String {
    xianyu_core::music::cover_url::encrypt_netease_pic_id(&pic_id)
}

/// 酷我专辑封面短路径 → 500 尺寸 URL（Core `build_kuwo_album_cover_url`）；
/// 无 `/` 分隔等非法形态返回 None。
#[frb(sync)]
pub fn build_kuwo_album_cover_url(web_albumpic_short: String, size: i64) -> Option<String> {
    xianyu_core::music::cover_url::build_kuwo_album_cover_url(
        &web_albumpic_short,
        size.max(0) as u32,
    )
}

/// 酷我封面 URL 归一（Core `normalize_kuwo_cover_url`）：http→https、
/// 非 zimg 域名换 img3.kuwo.cn；非酷我形态返回 None。
#[frb(sync)]
pub fn normalize_kuwo_cover_url(url: String) -> Option<String> {
    xianyu_core::music::cover_url::normalize_kuwo_cover_url(&url)
}

/// 简体→繁体转换（Core `s2t::s2t_convert`，两阶段由调用方串接）。
/// `word_map_json`：多字词组映射对象（键为词组原文）；`char_map_json`：
/// 单字映射对象（键为单字）。入参 JSON 非法或键非单字返回 None。
#[frb(sync)]
pub fn s2t_convert(text: String, word_map_json: String, char_map_json: String) -> Option<String> {
    let raw_words: serde_json::Map<String, serde_json::Value> =
        serde_json::from_str(&word_map_json).ok()?;
    let raw_chars: serde_json::Map<String, serde_json::Value> =
        serde_json::from_str(&char_map_json).ok()?;
    let word_map: std::collections::HashMap<String, String> = raw_words
        .into_iter()
        .filter_map(|(k, v)| v.as_str().map(|s| (k, s.to_string())))
        .collect();
    let char_map: std::collections::HashMap<char, char> = raw_chars
        .into_iter()
        .filter_map(|(k, v)| {
            let val = v.as_str()?;
            let kc = k.chars().next()?;
            if k.chars().count() != 1 {
                return None;
            }
            let vc = val.chars().next()?;
            if val.chars().count() != 1 {
                return None;
            }
            Some((kc, vc))
        })
        .collect();
    Some(xianyu_core::s2t::s2t_convert(&text, &word_map, &char_map))
}

/// 文件名清洗（Core `toolbox::rename::sanitize_filename`）：非法字符
/// `< > : " / \ | ? *` 逐个替换为 `_`，结果 trim。
#[frb(sync)]
pub fn sanitize_filename(name: String) -> String {
    xianyu_core::toolbox::sanitize_filename(&name)
}

#[cfg(test)]
mod core_ed3a3c7_api_tests {
    use super::*;

    #[test]
    fn parse_recommend_dsl_normalizes_and_fills_defaults() {
        let json = r#"{"strategies":[{"id":"a","type":"fresh","weight":0.5,"queries":[" 晴天 ",""],"reason":"r"},
            {"id":"b","type":"hot","weight":0,"queries":["x"],"reason":""}]}"#;
        let out = parse_recommend_dsl(json.into()).expect("should parse");
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        let strategies = v["strategies"].as_array().unwrap();
        assert_eq!(strategies.len(), 1);
        assert_eq!(strategies[0]["queries"][0], "晴天");
        assert_eq!(v["target_count"], 30);
        assert_eq!(v["daily_seed"], 0);
        assert_eq!(v["top_artist_names"].as_array().unwrap().len(), 0);
    }

    #[test]
    fn parse_recommend_dsl_top_artists_take_3() {
        let json = r#"{"profile":{"top_artists":[{"name":"A"},{"name":""},{"name":"B"},{"name":"C"},{"name":"D"}]},"strategies":[{"type":"fresh","weight":1,"queries":["q"]}]}"#;
        let out = parse_recommend_dsl(json.into()).unwrap();
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        let names: Vec<&str> = v["top_artist_names"]
            .as_array()
            .unwrap()
            .iter()
            .map(|x| x.as_str().unwrap())
            .collect();
        assert_eq!(names, vec!["A", "B", "C"]);
    }

    #[test]
    fn parse_recommend_dsl_rejects_invalid() {
        assert!(parse_recommend_dsl("not json".into()).is_none());
        assert!(parse_recommend_dsl(r#"{"strategies":[]}"#.into()).is_none());
    }

    #[test]
    fn merge_settings_by_section_cloud_wins_and_preserves_local() {
        let out = merge_settings_by_section(
            r#"{"theme":100,"volume":200}"#.into(),
            r#"{"theme":300}"#.into(),
            r#"{"theme":"dark","volume":0.5}"#.into(),
            r#"{"theme":"light"}"#.into(),
            vec!["theme".into(), "volume".into()],
        )
        .expect("merge ok");
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v["merged"]["theme"], "light");
        assert_eq!(v["merged"]["volume"], 0.5);
        assert_eq!(v["cloudWonKeys"], serde_json::json!(["theme"]));
        assert_eq!(v["localWonKeys"], serde_json::json!(["volume"]));
        assert_eq!(v["mergedTs"]["theme"], 300);
        assert_eq!(v["mergedTs"]["volume"], 200);
        // 云端账本缺失分节：即便云端 payload 有值也不采纳（cloud ts=0）
        let out2 = merge_settings_by_section(
            r#"{"theme":100}"#.into(),
            r#"{}"#.into(),
            r#"{"theme":"dark"}"#.into(),
            r#"{"theme":"light"}"#.into(),
            vec!["theme".into()],
        )
        .unwrap();
        let v2: serde_json::Value = serde_json::from_str(&out2).unwrap();
        assert_eq!(v2["merged"]["theme"], "dark");
        assert_eq!(v2["cloudWonKeys"], serde_json::json!([]));
    }

    #[test]
    fn merge_settings_by_section_rejects_invalid_json() {
        assert!(merge_settings_by_section(
            "not json".into(),
            "{}".into(),
            "{}".into(),
            "{}".into(),
            vec![],
        )
        .is_none());
    }

    #[test]
    fn rebind_pick_matches_dart_semantics() {
        let library = r#"[
            {"title":"晴天","artist":"周杰伦","durationMs":269000,"path":"a.mp3"},
            {"title":" 晴天 ","artist":"周杰伦","durationMs":270500,"path":"b.mp3"},
            {"title":"晴天","artist":"群星","durationMs":270000,"path":"c.mp3"}
        ]"#;
        let fields = vec!["title".into(), "artist".into(), "durationMs".into()];
        // 歌手命中加分优先：b.mp3（artistHit 且 diff 更小）
        assert_eq!(
            rebind_pick(
                "晴天".into(),
                "周杰伦".into(),
                Some(270000),
                library.into(),
                fields.clone()
            ),
            Some(1)
        );
        // 未知时长放行（entry_dur=0 → durOk 全放行，按 1000000-|diff| 计分，
        // 与 Dart 一致地选中首个命中的 a.mp3）
        assert_eq!(
            rebind_pick(
                "晴天".into(),
                "周杰伦".into(),
                None,
                library.into(),
                fields.clone()
            ),
            Some(0)
        );
        // 无命中
        assert_eq!(
            rebind_pick(
                "不存在".into(),
                "x".into(),
                Some(1000),
                library.into(),
                fields.clone()
            ),
            None
        );
        // 纯负分不入选（diff>1）
        assert_eq!(
            rebind_pick(
                "晴天".into(),
                "陌生歌手".into(),
                Some(200000),
                library.into(),
                fields
            ),
            None
        );
    }

    #[test]
    fn auth_crypto_roundtrip_and_vectors() {
        // AES-128-ECB PKCS7：FIPS-197 附录 C.1 已知向量
        // key=2b7e151628aed2a6abf7158809cf4f3c 对应 UTF-8 不可行，
        // 改用可打印 key 验证 base64 结构与可解性（长度 16）。
        let out = aes_ecb_pkcs7_encrypt_b64("hello world".into(), "0123456789abcdef".into())
            .expect("encrypt ok");
        assert!(!out.is_empty());
        // SPKI 解析：1024-bit 真实样例
        let b64 = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCZLyV4gHNDUGJMZoOcYauxmNEsKrc0TlLeBEVVIIQNzG4WqjimceOj5R9ETwDeeSN3yejAKLGHgx83lyy2wBjvnbfm/nLObyWwQD/09CmpZdxoFYCH6rdDjRpwZOZ2nXSZpgkZXoOBkfNXNxnN74aXtho2dqBynTw3NFTWyQl8BQIDAQAB";
        let spki = parse_spki_public_key(b64.into()).expect("parse ok");
        assert_eq!(spki.exponent_hex, "010001");
        // 不剥离 INTEGER 前导 0x00：129 字节 → 258 个 hex 字符（与 Dart 原样一致）
        assert_eq!(spki.modulus_hex.len(), 258);
        assert!(spki.modulus_hex.starts_with("00"));
        assert!(parse_spki_public_key("###".into()).is_none());
        // RSA hex/b64 输出定长（1024-bit → 256 hex / 128 b64 字节）
        let hex_out = rsa_pkcs1_encrypt_hex(
            "16608240512".into(),
            spki.modulus_hex.clone(),
            "010001".into(),
        )
        .expect("rsa ok");
        assert_eq!(hex_out.len(), 256);
        let b64_out =
            rsa_pkcs1_encrypt_b64("16608240512".into(), spki.modulus_hex, "010001".into())
                .expect("rsa ok");
        assert!(!b64_out.is_empty());
    }

    #[test]
    fn cloud_split_filename_matches_dart() {
        let p = cloud_split_filename("01. 晴天 - 周杰伦 (FLAC).mp3".into());
        assert_eq!(p.title, "晴天");
        assert_eq!(p.artist.as_deref(), Some("周杰伦"));
        assert!(p
            .quality_tags
            .iter()
            .any(|t| t.to_lowercase().contains("flac")));
        let single = cloud_split_filename("plain song.wav".into());
        assert_eq!(single.title, "plain song");
        assert!(single.artist.is_none());
    }

    #[test]
    fn mf_script_extracts_version_and_src_url() {
        let s = "module.exports = {\n  platform: 'kw',\n  version: '1.2.3',\n  srcUrl: 'https://a.com/x.js',\n};";
        assert_eq!(
            extract_musicfree_version(s.into()).as_deref(),
            Some("1.2.3")
        );
        assert_eq!(
            extract_musicfree_src_url(s.into()).as_deref(),
            Some("https://a.com/x.js")
        );
        assert_eq!(extract_musicfree_version("console.log(1)".into()), None);
    }

    #[test]
    fn error_patterns_lists_are_loaded() {
        assert!(!quality_unsupported_patterns().is_empty());
        assert!(!platform_banned_patterns().is_empty());
        assert!(!capability_patterns().is_empty());
        assert!(!auth_fail_patterns().is_empty());
        assert!(!deterministic_failure_patterns().is_empty());
    }
}

#[cfg(test)]
mod core_7202283_api_tests {
    use super::*;

    #[test]
    fn normalize_lyric_boundaries_matches_dart_semantics() {
        // gap=4000 → lead-in=300 → end=4700
        let out = normalize_lyric_boundaries(
            r#"[{"time_ms":1000,"end_ms":1000,"text":"a","extra":true},{"time_ms":5000,"end_ms":8000}]"#.into(),
        )
        .expect("ok");
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v[0]["end_ms"], 4700);
        assert_eq!(v[0]["extra"], true); // 未知字段透传
        assert_eq!(v[1]["end_ms"], 8000);
        // 末行无效端点 → start+5000
        let out2 = normalize_lyric_boundaries(r#"[{"time_ms":1000,"end_ms":0}]"#.into()).unwrap();
        let v2: serde_json::Value = serde_json::from_str(&out2).unwrap();
        assert_eq!(v2[0]["end_ms"], 6000);
        // 多字词拆分：romaji 仅保留在首字词
        let out3 = normalize_lyric_boundaries(
            r#"[{"time_ms":1000,"end_ms":5000,"words":[{"text":"ab","start":1.0,"end":3.0,"romaji":"xy"}]}]"#.into(),
        )
        .unwrap();
        let v3: serde_json::Value = serde_json::from_str(&out3).unwrap();
        let words = v3[0]["words"].as_array().unwrap();
        assert_eq!(words.len(), 2);
        assert_eq!(words[0]["romaji"], "xy");
        assert!(words[1]["romaji"].is_null());
        assert!(normalize_lyric_boundaries("not json".into()).is_none());
    }

    #[test]
    fn sync_song_hash_paths_and_keys() {
        assert!(is_online_sync_path("lx://kw/123".into()));
        assert!(is_online_sync_path("remote://a/b".into()));
        assert!(!is_online_sync_path("/sdcard/a.mp3".into()));
        // song_diff_key：hash 字段格式非法 → 忽略客户端值走重算（返回合法键）
        assert!(song_diff_key(r#"{"title":"t","artist":"","song_hash":""}"#.into()).is_some());
        assert!(song_diff_key("not json".into()).is_none());
    }

    #[test]
    fn match_norm_fns_match_dart() {
        assert_eq!(
            strong_norm("晴天 (Live)".into()),
            strong_norm("晴天".into())
        );
        assert_eq!(strong_norm("  Hello, World! ".into()), "helloworld");
        assert_eq!(first_artist("A、B&C,D".into()), "A");
        assert_eq!(loose_norm("Hello - World_V2".into()), "helloworldv2");
        assert!(loose_contains("Hello - World".into(), "hello world".into()));
        assert!(!loose_contains("晴天（Live）".into(), "晴天".into()));
        assert_eq!(simple_norm("  Song (DJ)  ".into()), "song (dj)");
    }

    #[test]
    fn media_platform_fns_roundtrip() {
        assert_eq!(
            sanitize_media_url("xx https://a.com/x?k=1,, ".into()),
            "https://a.com/x?k=1"
        );
        assert_eq!(sanitize_media_url("no url here".into()), "");
        let headers = normalize_media_request_headers(
            "https://service.kugou.com/v1/x".into(),
            r#"{"X":"1"}"#.into(),
        )
        .unwrap();
        let v: serde_json::Value = serde_json::from_str(&headers).unwrap();
        assert_eq!(v["X"], "1");
        assert_eq!(v["Referer"], "https://www.kugou.com/");
        assert!(normalize_media_request_headers("u".into(), "bad".into()).is_none());
    }

    #[test]
    fn recommend_batch_fns_match_dart() {
        assert_eq!(pick_batch_seed(5, 2), 5 + 2 * 7919);
        assert_eq!(interval_to_ms("03:45".into()), 225000);
        assert_eq!(interval_to_ms("bad".into()), 0);
        assert_eq!(
            recommend_exclusion_key("晴天 (Live)".into(), "A、B".into()),
            "晴天|a"
        );
        assert_eq!(recommend_dedup_key("晴天".into(), "".into()), None);
        assert_eq!(
            recommend_dedup_key("晴天".into(), "周杰伦".into()).as_deref(),
            Some("晴天|周杰伦")
        );
        // 洗牌确定性：同 seed 同序
        let items = r#"[{"i":1},{"i":2},{"i":3},{"i":4},{"i":5}]"#;
        let a = recommend_shuffle_picked(items.into(), 42, 3).unwrap();
        let b = recommend_shuffle_picked(items.into(), 42, 3).unwrap();
        assert_eq!(a, b);
        let va: serde_json::Value = serde_json::from_str(&a).unwrap();
        assert_eq!(va.as_array().unwrap().len(), 3);
        assert!(recommend_shuffle_picked("bad".into(), 1, 3).is_none());
        // local_date_key 形态
        let dk = local_date_key();
        assert_eq!(dk.len(), 10);
        assert_eq!(dk.as_bytes()[4], b'-');
    }

    #[test]
    fn validation_and_cover_and_s2t_and_filename() {
        assert!(is_valid_email("a@b.com".into()));
        assert!(!is_valid_email("a@b".into()));
        assert!(!is_valid_email("a@.com".into()));
        assert_eq!(validate_ciyuanxi_id("abc123".into()), None);
        assert!(validate_ciyuanxi_id("abc".into()).is_some());
        // 网易 picId 加密：无歧义性（非空、url-safe base64 字符集）
        let enc = encrypt_netease_pic_id("109951".into());
        assert!(!enc.is_empty() && !enc.contains('/') && !enc.contains('+'));
        assert_eq!(
            build_kuwo_album_cover_url("90/120/abc.jpg".into(), 500).as_deref(),
            Some("https://img3.kuwo.cn/star/albumcover/500/120/abc.jpg")
        );
        // Core 版不要求含 `/` 段：无尺寸段时原样拼接（Dart 侧保留空/无 `/` 前置 guard）
        assert_eq!(
            build_kuwo_album_cover_url("noseparator".into(), 500).as_deref(),
            Some("https://img3.kuwo.cn/star/albumcover/noseparator")
        );
        assert_eq!(
            normalize_kuwo_cover_url("http://img4.kuwo.cn/a/b.jpg".into()).as_deref(),
            Some("https://img3.kuwo.cn/a/b.jpg")
        );
        // 非酷我域名原样透传（Dart 侧 None/透传均回退原值）
        assert_eq!(
            normalize_kuwo_cover_url("https://example.com/x.jpg".into()).as_deref(),
            Some("https://example.com/x.jpg")
        );
        // s2t：词组优先（「检查」→单字回退链）。字表由调用方传入，这里用自造表验证算法
        let out = s2t_convert(
            "检查头".into(),
            r#"{"检查":"檢查"}"#.into(),
            r#"{"检":"檢","查":"查","头":"頭"}"#.into(),
        )
        .unwrap();
        assert_eq!(out, "檢查頭");
        // 空表原样返回
        assert_eq!(
            s2t_convert("abc".into(), "{}".into(), "{}".into()).as_deref(),
            Some("abc")
        );
        assert!(s2t_convert("x".into(), "bad".into(), "{}".into()).is_none());
        assert_eq!(
            sanitize_filename("a<b>c:d\"e/f\\g|h?i*j".into()),
            "a_b_c_d_e_f_g_h_i_j"
        );
        assert_eq!(sanitize_filename("  x y  ".into()), "x y");
    }
}

// =========================================================================
// 设置统一后端存储（settings_store）：键 = Dart 字段名，值 = JSON 原始值。
// 与设置同步 payload 同键空间，存储/同步/恢复一源三用。
// =========================================================================

/// 全量读取设置 kv，返回 `{ "字段名": 原始JSON值, ... }` 对象 JSON 串。
pub fn settings_kv_get_all(db_path: String) -> Result<String, String> {
    let conn = open_conn(&db_path)?;
    xianyu_core::settings_store::get_all_settings_json(&conn).map_err(String::from)
}

/// 批量 upsert 设置 kv（单事务）。`entries_json` 为
/// `{ "字段名": 原始JSON值, ... }`；空对象 no-op。
pub fn settings_kv_set(db_path: String, entries_json: String) -> Result<(), String> {
    let mut conn = open_conn(&db_path)?;
    xianyu_core::settings_store::set_settings_json(&mut conn, &entries_json).map_err(String::from)
}

/// 批量删除设置 kv（`keys_json` 为键名 JSON 数组），返回删除行数。
pub fn settings_kv_delete(db_path: String, keys_json: String) -> Result<i64, String> {
    let mut conn = open_conn(&db_path)?;
    Ok(xianyu_core::settings_store::delete_settings_keys(&mut conn, &keys_json)? as i64)
}

// =========================================================================
// 排行榜 payload 归一化（统一后端 leaderboard 模块）：字段归一 + is_me
// 双保险 + total_users 回落，三端单点语义。
// =========================================================================

/// 归一化单个周期排行榜 payload；`viewer_ciyuanxi_id` 为空表示未登录视角。
pub fn normalize_leaderboard(
    payload_json: String,
    viewer_ciyuanxi_id: Option<String>,
) -> Result<String, String> {
    xianyu_core::leaderboard::normalize_leaderboard_payload(
        &payload_json,
        viewer_ciyuanxi_id.as_deref(),
    )
    .map_err(String::from)
}

// =========================================================================
// 音频头预取缓存（Core player::audio_head_cache 单点实现）
// =========================================================================

/// 音频头缓存条目快照（FRB 传输用，字段与 Dart AudioHeadEntry 对齐）。
#[derive(Clone, Debug)]
pub struct AudioHeadEntryDto {
    pub bytes: Vec<u8>,
    pub range_ok: bool,
    pub total_length: i64,
    pub content_type: Option<String>,
    pub stored_at_ms: i64,
}

fn audio_head_entry_to_dto(
    entry: xianyu_core::player::audio_head_cache::HeadEntryDto,
) -> AudioHeadEntryDto {
    AudioHeadEntryDto {
        bytes: entry.bytes,
        range_ok: entry.range_ok,
        total_length: entry.total_length as i64,
        content_type: entry.content_type,
        stored_at_ms: entry.stored_at_ms as i64,
    }
}

#[frb(sync)]
pub fn audio_head_register_headers(
    url: String,
    headers: std::collections::HashMap<String, String>,
) {
    xianyu_core::player::audio_head_cache::register_headers(&url, Some(headers));
}

#[frb(sync)]
pub fn audio_head_headers_for(url: String) -> Option<std::collections::HashMap<String, String>> {
    xianyu_core::player::audio_head_cache::headers_for(&url)
}

#[frb(sync)]
pub fn audio_head_lookup(url: String) -> Option<AudioHeadEntryDto> {
    xianyu_core::player::audio_head_cache::lookup_dto(&url).map(audio_head_entry_to_dto)
}

#[frb(sync)]
pub fn audio_head_lookup_for_play(url: String) -> Option<AudioHeadEntryDto> {
    xianyu_core::player::audio_head_cache::lookup_for_play_dto(&url).map(audio_head_entry_to_dto)
}

#[frb(sync)]
pub fn audio_head_clear() {
    xianyu_core::player::audio_head_cache::clear();
}

pub async fn audio_head_prefetch(
    url: String,
    headers: Option<std::collections::HashMap<String, String>>,
    max_bytes: i64,
) -> bool {
    xianyu_core::player::audio_head_cache::prefetch_async(url, headers, max_bytes.max(0) as u64)
        .await
}

#[cfg(test)]
mod match_norm_perf_tests {
    #[test]
    fn match_norm_matches_core_reference() {
        let samples = [
            "  晴天 (Live 现场版) #$  ",
            "Jay Chou - 七里香【珍藏版】_",
            "A・B～C！Hello, World.",
            "  未闭合 (括号 ",
            "歌名【特别版】（Remix）",
            "  Solo / Feat. Someone ",
            "A、B&C,D / E",
            "İ I ı ß Σ abc",
            "\u{00a0}\u{3000}　空 白\t\n",
            "",
            "   ",
            "😀😀 a",
            "😀",
        ];
        // 生成 6000 个混合括号/闭合符/Unicode 空白/代理项 emoji/大小写字符的确定性随机串
        let alphabet: Vec<char> =
            "（(【[]）)】 ] \t\n\u{85}\u{a0}\u{feff}'’`·・~～!！?？.。,，、-_【】/+&abcXYZ晴天"
                .chars()
                .collect();
        let mut seed: u64 = 0x9e3779b97f4a7c15;
        let mut next_u64 = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        let mut generated = Vec::new();
        for _ in 0..6000 {
            let len = (next_u64() % 36) as usize;
            let mut s = String::new();
            for _ in 0..len {
                s.push(alphabet[(next_u64() as usize) % alphabet.len()]);
            }
            generated.push(s);
        }
        for s in samples
            .iter()
            .map(|s| s.to_string())
            .chain(generated.iter().cloned())
        {
            assert_eq!(
                super::strong_norm(s.clone()),
                xianyu_core::music::match_norm::strong_norm(&s)
            );
            assert_eq!(
                super::loose_norm(s.clone()),
                xianyu_core::music::match_norm::loose_norm(&s)
            );
            assert_eq!(
                super::simple_norm(s.clone()),
                xianyu_core::music::match_norm::simple_norm(&s)
            );
            assert_eq!(
                super::first_artist(s.clone()),
                xianyu_core::music::match_norm::first_artist(&s)
            );
        }
        for s in samples {
            for t in samples {
                assert_eq!(
                    super::loose_contains(s.into(), t.into()),
                    xianyu_core::music::match_norm::loose_contains(s, t),
                    "pair {s:?} / {t:?}"
                );
            }
        }
        for chunk in generated.chunks(3).take(2000) {
            if chunk.len() == 3 {
                assert_eq!(
                    super::loose_contains(chunk[0].clone(), chunk[1].clone()),
                    xianyu_core::music::match_norm::loose_contains(&chunk[0], &chunk[1])
                );
            }
        }
    }

    #[test]
    fn match_norm_hot_path_release_bench() {
        use std::time::Instant;
        let corpus: Vec<String> = (0..2000)
            .map(|i| {
                [
                    format!("  晴天 (Live 现场版) #{i}  "),
                    format!("Jay Chou - 七里香【珍藏版】_{i}"),
                    format!("A・B～C！Hello, World. {i}"),
                    format!("  未闭合 (括号 {i}"),
                    format!("歌名【特别版】（Remix）{i}"),
                    format!("  Solo / Feat. Someone {i}"),
                ][i % 6]
                    .clone()
            })
            .collect();
        let bench = |name: &str, f: &dyn Fn() -> usize| {
            f();
            let mut runs = Vec::new();
            for _ in 0..5 {
                let t = Instant::now();
                let sink = f();
                runs.push((t.elapsed().as_secs_f64() * 1e6 / 2000.0, sink));
            }
            runs.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap());
            println!("RUST_PERF_METRIC {{\"scenario\":\"{name}\",\"median_us_per_call\":{:.3},\"median_ms_per_2000\":{:.3},\"sink\":{}}}", runs[2].0, runs[2].0 * 2000.0 / 1000.0, runs[2].1);
        };
        bench("rust_strong_norm_per_call", &|| {
            let mut acc = 0usize;
            for s in &corpus {
                acc += super::strong_norm(s.clone()).len();
            }
            acc
        });
        bench("rust_loose_norm_per_call", &|| {
            let mut acc = 0usize;
            for s in &corpus {
                acc += super::loose_norm(s.clone()).len();
            }
            acc
        });
        bench("rust_loose_contains_per_call", &|| {
            let mut acc = 0usize;
            for (i, s) in corpus.iter().enumerate() {
                if super::loose_contains(s.clone(), corpus[(i + 1) % corpus.len()].clone()) {
                    acc += 1;
                }
            }
            acc
        });
        bench("rust_first_artist_per_call", &|| {
            let mut acc = 0usize;
            for s in &corpus {
                acc += super::first_artist(s.clone()).len();
            }
            acc
        });
        bench("rust_simple_norm_per_call", &|| {
            let mut acc = 0usize;
            for s in &corpus {
                acc += super::simple_norm(s.clone()).len();
            }
            acc
        });
    }
}

#[cfg(test)]
mod cache_service_tests;
// =========================================================================
// 存储空间管理（Core storage_manager 三端共用薄包装；JSON camelCase 契约）
// =========================================================================

fn parse_storage_paths(
    paths_json: String,
) -> Result<xianyu_core::music::storage_manager::StoragePaths, String> {
    let mut paths: xianyu_core::music::storage_manager::StoragePaths =
        serde_json::from_str(&paths_json).map_err(|e| e.to_string())?;
    if paths
        .stream_cache_dir
        .as_deref()
        .map_or(true, |s| s.trim().is_empty())
    {
        let dir = xianyu_core::player::stream_cache::get_cache_dir_str();
        if !dir.is_empty() {
            paths.stream_cache_dir = Some(dir);
        }
    }
    Ok(paths)
}

/// 汇总各缓存分类占用（后台线程执行）。
pub fn storage_report(paths_json: String) -> Result<String, String> {
    let paths = parse_storage_paths(paths_json)?;
    let report =
        xianyu_core::music::storage_manager::storage_report(&paths).map_err(|e| e.to_string())?;
    serde_json::to_string(&report).map_err(|e| e.to_string())
}

/// 清理指定缓存分类（`cover_cache` 联动封面索引；`library_db` 拒绝清理）。
pub fn clear_storage_category(paths_json: String, category_id: String) -> Result<String, String> {
    let paths = parse_storage_paths(paths_json)?;
    let result = xianyu_core::music::storage_manager::clear_storage_category(&paths, &category_id)
        .map_err(|e| e.to_string())?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 一键清理全部可安全清理的缓存（不包含曲库数据库本体）。
pub fn clear_all_storage_caches(paths_json: String) -> Result<String, String> {
    let paths = parse_storage_paths(paths_json)?;
    let result = xianyu_core::music::storage_manager::clear_all_storage_caches(&paths)
        .map_err(|e| e.to_string())?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 曲库数据库 VACUUM 压缩（维护操作，返回压缩前后体积 JSON）。
pub fn vacuum_library_db(db_path: String) -> Result<String, String> {
    let result = xianyu_core::music::storage_manager::vacuum_library_db(&db_path)
        .map_err(|e| e.to_string())?;
    serde_json::to_string(&result).map_err(|e| e.to_string())
}

/// 解析插件原始 JSON 的发行时间秒级时间戳（Core `recommend_match` 单一实现，无则 0）。
#[frb(sync)]
pub fn recommend_extract_release_ts(raw_json: String) -> i64 {
    xianyu_core::music::recommend_match::extract_release_ts_from_json(&raw_json)
}

/// 猜你喜欢候选最佳可播匹配下标（Core `recommend_match` 单一实现），无匹配返回 -1。
/// `candidates_json` 为 `[{title,artist,duration_ms}]` 数组字符串。
#[frb(sync)]
pub fn recommend_pick_guess_match_index(
    target_title: String,
    target_singer: String,
    candidates_json: String,
) -> i64 {
    xianyu_core::music::recommend_match::pick_guess_match_index_from_json(
        &target_title,
        &target_singer,
        &candidates_json,
    )
}
