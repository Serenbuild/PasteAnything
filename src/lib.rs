// One handle per serial caller. All input buffers and callback results are borrowed
// for the duration of the call only. See App/Core.h for the C interface.
use rusqlite::{params, Connection, Result};
use std::ffi::{c_char, c_void, CStr, CString};
use std::slice;

const TEXT: i32 = 1;
const FILES: i32 = 2;
const PNG: i32 = 3;
const MAX_BYTES: usize = 512 * 1024;
const DISK_BUDGET: i64 = 64 * 1024 * 1024;
const MAX_PINS: i64 = 25;

fn private_file(path: &str) -> std::io::Result<()> {
    use std::fs::{self, OpenOptions};
    use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
    match OpenOptions::new().write(true).create_new(true).mode(0o600).open(path) {
        Ok(_) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
            let meta = fs::symlink_metadata(path)?;
            if !meta.is_file() || meta.nlink() != 1 {
                return Err(std::io::ErrorKind::InvalidInput.into());
            }
            fs::set_permissions(path, fs::Permissions::from_mode(0o600))
        }
        Err(e) => Err(e),
    }
}

fn open(path: &str) -> Result<Connection> {
    if path != ":memory:" {
        private_file(path).map_err(|_| rusqlite::Error::InvalidPath(path.into()))?;
    }
    let db = Connection::open(path)?;
    db.execute_batch(
        "
        PRAGMA cache_size=-384;
        PRAGMA mmap_size=0;
        PRAGMA journal_mode=TRUNCATE;
        PRAGMA secure_delete=ON;
        PRAGMA foreign_keys=ON;
        PRAGMA temp_store=MEMORY;
        CREATE TABLE IF NOT EXISTS clips(
            id INTEGER PRIMARY KEY AUTOINCREMENT, digest BLOB UNIQUE NOT NULL,
            kind INTEGER NOT NULL, title TEXT NOT NULL, pinned INTEGER NOT NULL DEFAULT 0,
            seq INTEGER NOT NULL, size INTEGER NOT NULL);
        CREATE INDEX IF NOT EXISTS ranked ON clips(pinned DESC,seq DESC);
        CREATE INDEX IF NOT EXISTS newest ON clips(seq DESC);
        CREATE TABLE IF NOT EXISTS bodies(
            id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, data BLOB NOT NULL);
    ",
    )?;
    Ok(db)
}

fn trim(db: &Connection, limit: i32) -> Result<()> {
    db.execute("DELETE FROM clips WHERE id IN (SELECT id FROM clips WHERE pinned=0 ORDER BY seq DESC LIMIT -1 OFFSET ?)", [limit.clamp(1,1000)])?;
    let mut total: i64 =
        db.query_row("SELECT coalesce(sum(size),0) FROM clips", [], |r| r.get(0))?;
    while total > DISK_BUDGET {
        let (id, size): (i64, i64) = db.query_row(
            "SELECT id,size FROM clips WHERE pinned=0 ORDER BY seq LIMIT 1",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        db.execute("DELETE FROM clips WHERE id=?", [id])?;
        total -= size;
    }
    Ok(())
}

fn save(db: &mut Connection, kind: i32, bytes: &[u8], label: &str, limit: i32) -> Result<bool> {
    if bytes.is_empty() || bytes.len() > MAX_BYTES || !matches!(kind, TEXT | FILES | PNG) {
        return Ok(false);
    }
    let mut hash = blake3::Hasher::new();
    hash.update(&kind.to_le_bytes()).update(bytes);
    let digest = hash.finalize();
    let title = label
        .chars()
        .take(140)
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect::<String>();
    let tx = db.transaction()?;
    let seq: i64 = tx.query_row("SELECT coalesce(max(seq),0)+1 FROM clips", [], |r| r.get(0))?;
    if tx.execute(
        "UPDATE clips SET seq=?1 WHERE digest=?2",
        params![seq, digest.as_bytes().as_slice()],
    )? == 0
    {
        tx.execute(
            "INSERT INTO clips(digest,kind,title,seq,size) VALUES(?,?,?,?,?)",
            params![
                digest.as_bytes().as_slice(),
                kind,
                title,
                seq,
                bytes.len() as i64
            ],
        )?;
        tx.execute(
            "INSERT INTO bodies VALUES(?,?)",
            params![tx.last_insert_rowid(), bytes],
        )?;
    }
    trim(&tx, limit)?;
    tx.commit()?;
    Ok(true)
}

fn page(
    db: &Connection,
    q: &str,
    offset: i32,
    mut emit: impl FnMut(i64, i32, i32, &str),
) -> Result<()> {
    let mut stmt = db.prepare(
        "SELECT id,kind,pinned,title FROM clips
        WHERE ?1='' OR instr(lower(title),lower(?1))>0 OR
        (kind=1 AND EXISTS (SELECT 1 FROM bodies WHERE bodies.id=clips.id
          AND instr(lower(CAST(data AS TEXT)),lower(?1))>0))
        ORDER BY pinned DESC,seq DESC LIMIT 9 OFFSET ?2",
    )?;
    let mut rows = stmt.query(params![q, offset.max(0)])?;
    while let Some(r) = rows.next()? {
        emit(r.get(0)?, r.get(1)?, r.get(2)?, r.get_ref(3)?.as_str()?);
    }
    Ok(())
}

fn edit(db: &mut Connection, action: i32, id: i64, limit: i32) -> Result<bool> {
    let tx = db.transaction()?;
    let changed=match action {
        1=>tx.execute("UPDATE clips SET pinned=1-pinned WHERE id=? AND (pinned=1 OR (SELECT count(*) FROM clips WHERE pinned=1)<?)",params![id,MAX_PINS])?>0,
        2=>tx.execute("DELETE FROM clips WHERE id=?",[id])?>0,
        3=>{tx.execute("DELETE FROM clips WHERE pinned=0",[])?;true},
        4=>{trim(&tx,id.clamp(1,1000) as i32)?;true},
        _=>false
    };
    if action == 1 && changed {
        // Retain the just-unpinned clip at the front of ordinary history.
        tx.execute("UPDATE clips SET seq=(SELECT max(seq)+1 FROM clips) WHERE id=? AND pinned=0", [id])?;
        trim(&tx, limit)?;
    }
    tx.commit()?;
    Ok(changed)
}

type Row = extern "C" fn(*mut c_void, i64, i32, i32, *const c_char);
type Payload = extern "C" fn(*mut c_void, i32, *const u8, usize);

#[no_mangle]
unsafe extern "C" fn pa_open(path: *const c_char) -> *mut Connection {
    if path.is_null() {
        return std::ptr::null_mut();
    }
    CStr::from_ptr(path)
        .to_str()
        .ok()
        .and_then(|s| open(s).ok())
        .map_or(std::ptr::null_mut(), |db| Box::into_raw(Box::new(db)))
}
#[no_mangle]
unsafe extern "C" fn pa_close(db: *mut Connection) {
    if !db.is_null() {
        drop(Box::from_raw(db))
    }
}
#[no_mangle]
unsafe extern "C" fn pa_save(
    db: *mut Connection,
    kind: i32,
    p: *const u8,
    n: usize,
    label: *const c_char,
    limit: i32,
) -> i32 {
    if db.is_null() || p.is_null() || n == 0 || n > MAX_BYTES || label.is_null() {
        return 0;
    }
    save(
        &mut *db,
        kind,
        slice::from_raw_parts(p, n),
        &CStr::from_ptr(label).to_string_lossy(),
        limit,
    )
    .unwrap_or(false) as i32
}
#[no_mangle]
unsafe extern "C" fn pa_page(
    db: *mut Connection,
    q: *const c_char,
    offset: i32,
    ctx: *mut c_void,
    cb: Row,
) -> i32 {
    if db.is_null() || q.is_null() {
        return 0;
    }
    page(
        &*db,
        &CStr::from_ptr(q).to_string_lossy(),
        offset,
        |id, k, p, t| {
            if let Ok(s) = CString::new(t) {
                cb(ctx, id, k, p, s.as_ptr());
            }
        },
    )
    .is_ok() as i32
}
#[no_mangle]
unsafe extern "C" fn pa_read(db: *mut Connection, id: i64, ctx: *mut c_void, cb: Payload) -> i32 {
    if db.is_null() {
        return 0;
    }
    (*db)
        .query_row(
            "SELECT kind,data FROM clips JOIN bodies USING(id) WHERE id=?",
            [id],
            |r| {
                let b = r.get_ref(1)?.as_blob()?;
                cb(ctx, r.get(0)?, b.as_ptr(), b.len());
                Ok(())
            },
        )
        .is_ok() as i32
}
#[no_mangle]
unsafe extern "C" fn pa_edit(db: *mut Connection, action: i32, id: i64, limit: i32) -> i32 {
    if db.is_null() {
        return 0;
    }
    edit(&mut *db, action, id, limit).unwrap_or(false) as i32
}

#[cfg(test)]
mod tests {
    use super::*;
    fn list(db: &Connection, q: &str, start: i32) -> Vec<(i64, i32, String)> {
        let mut v = vec![];
        page(db, q, start, |id, _, p, t| v.push((id, p, t.to_owned()))).unwrap();
        v
    }
    fn add(db: &mut Connection, s: &str, n: i32) {
        assert!(save(db, TEXT, s.as_bytes(), s, n).unwrap())
    }
    #[test]
    fn history_is_private_and_linked_paths_are_refused() {
        use std::os::unix::fs::{symlink, PermissionsExt};
        let root = std::env::temp_dir().join(format!("paste-test-{}", std::process::id()));
        std::fs::create_dir(&root).unwrap();
        let file = root.join("history");
        std::fs::write(&file, b"").unwrap();
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).unwrap();
        drop(open(file.to_str().unwrap()).unwrap());
        assert_eq!(std::fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o600);
        let link = root.join("alias");
        symlink(&file, &link).unwrap();
        assert!(open(link.to_str().unwrap()).is_err());
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn unpin_trims_immediately_at_every_limit() {
        for limit in [50, 200, 1000] {
            let mut db = open(":memory:").unwrap();
            add(&mut db, "first", limit);
            assert!(edit(&mut db, 1, 1, limit).unwrap());
            for i in 0..limit { add(&mut db, &i.to_string(), limit); }
            assert!(edit(&mut db, 1, 1, limit).unwrap());
            let count: i32 = db.query_row("SELECT count(*) FROM clips WHERE pinned=0", [], |r| r.get(0)).unwrap();
            assert_eq!(count, limit);
            assert_eq!(list(&db, "", 0)[0].0, 1);
        }
    }
    #[test]
    fn pin_dedup_and_clear() {
        let mut db = open(":memory:").unwrap();
        add(&mut db, "蓝色", 2);
        edit(&mut db, 1, 1, 1000).unwrap();
        for s in ["blue", "green", "red", "蓝色", "green"] {
            add(&mut db, s, 2)
        }
        assert_eq!(
            list(&db, "", 0),
            vec![
                (1, 1, "蓝色".into()),
                (3, 0, "green".into()),
                (4, 0, "red".into())
            ]
        );
        edit(&mut db, 3, 0, 1000).unwrap();
        assert_eq!(list(&db, "", 0).len(), 1);
        edit(&mut db, 2, 1, 1000).unwrap();
        assert_eq!(
            db.query_row("SELECT count(*) FROM bodies", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            0
        );
    }
    #[test]
    fn search_pages_and_literal_query() {
        let mut db = open(":memory:").unwrap();
        for i in 0..17 {
            add(&mut db, &format!("中文{i}"), 30)
        }
        add(&mut db, &format!("{}ABC中文%_", "x".repeat(200)), 30);
        assert_eq!(list(&db, "abc中文%_", 0).len(), 1);
        assert_eq!(list(&db, "中文", 9).len(), 9);
        assert!(list(&db, "中文", 18).is_empty());
        assert_eq!(list(&db, "%' OR 1=1", 0).len(), 0);
    }
    #[test]
    fn bounded_binary_and_pin_limit() {
        let mut db = open(":memory:").unwrap();
        assert!(!save(&mut db, PNG, &vec![9; MAX_BYTES + 1], "", 1).unwrap());
        for i in 1..=26 {
            add(&mut db, &format!("{i}"), 30);
            assert_eq!(edit(&mut db, 1, i, 1000).unwrap(), i <= 25);
        }
        assert!(save(&mut db, FILES, b"26", "26", 2).unwrap());
        assert_eq!(list(&db, "26", 0).len(), 2);
    }
    #[test]
    fn disk_budget() {
        let mut db = open(":memory:").unwrap();
        for i in 0..130 {
            save(&mut db, PNG, &vec![i; MAX_BYTES], "png", 1000).unwrap();
        }
        assert_eq!(list(&db, "", 127).len(), 1);
        assert_eq!(list(&db, "", 0)[0].0, 130);
    }
}
