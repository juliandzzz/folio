use std::env;
use std::fs::{self, File};
use std::io::{BufWriter, Write};
use std::path::Path;

fn main() {
    let crate_dir = env::var("CARGO_MANIFEST_DIR").unwrap();
    let out_dir = env::var("OUT_DIR").unwrap();

    let repo_root = Path::new(&crate_dir)
        .parent()
        .and_then(|p| p.parent())
        .expect("crates/folio-core must reside two levels below repo root");
    let plist_path = repo_root.join("Resources").join("CharacterConversion.plist");

    println!("cargo:rerun-if-changed={}", plist_path.display());
    println!("cargo:rerun-if-changed=src/lib.rs");
    println!("cargo:rerun-if-changed=src/c_abi.rs");
    println!("cargo:rerun-if-changed=src/transcoder.rs");
    println!("cargo:rerun-if-changed=src/parser");
    println!("cargo:rerun-if-changed=src/parsers");
    println!("cargo:rerun-if-changed=src/fts");
    println!("cargo:rerun-if-changed=cbindgen.toml");
    println!("cargo:rustc-link-lib=sqlite3");

    let val = plist::Value::from_file(&plist_path)
        .unwrap_or_else(|e| panic!("Failed to read {}: {}", plist_path.display(), e));
    let dict = val
        .as_dictionary()
        .expect("CharacterConversion.plist root must be a dictionary");

    let tables_path = Path::new(&out_dir).join("transcoder_tables.rs");
    let mut f = BufWriter::new(File::create(&tables_path).expect("Failed to create tables file"));

    let mut tex_to_roman = phf_codegen::Map::<&str>::new();
    if let Some(t2r) = dict.get("TeX to Roman").and_then(|v| v.as_dictionary()) {
        for (k, v) in t2r {
            if let Some(s) = v.as_string() {
                tex_to_roman.entry(k.as_str(), &format!("{:?}", s));
            }
        }
    }
    write!(
        &mut f,
        "pub static TEX_TO_ROMAN: phf::Map<&'static str, &'static str> = {};\n\n",
        tex_to_roman.build()
    ).unwrap();

    let mut roman_to_tex = phf_codegen::Map::<&str>::new();
    if let Some(r2t) = dict.get("Roman to TeX").and_then(|v| v.as_dictionary()) {
        for (k, v) in r2t {
            if let Some(s) = v.as_string() {
                roman_to_tex.entry(k.as_str(), &format!("{:?}", s));
            }
        }
    }
    if let Some(ow) = dict.get("One-Way Conversions").and_then(|v| v.as_dictionary()) {
        for (k, v) in ow {
            if let Some(s) = v.as_string() {
                roman_to_tex.entry(k.as_str(), &format!("{:?}", s));
            }
        }
    }
    write!(
        &mut f,
        "pub static ROMAN_TO_TEX: phf::Map<&'static str, &'static str> = {};\n\n",
        roman_to_tex.build()
    ).unwrap();

    let mut tex_acc_to_comb = phf_codegen::Map::<char>::new();
    if let Some(t2ra) = dict.get("TeX to Roman Accents").and_then(|v| v.as_dictionary()) {
        for (k, v) in t2ra {
            if let (Some(k_ch), Some(v_str)) = (k.chars().next(), v.as_string()) {
                if let Some(v_ch) = v_str.chars().next() {
                    tex_acc_to_comb.entry(k_ch, &format!("{:?}", v_ch));
                }
            }
        }
    }
    write!(
        &mut f,
        "pub static TEX_ACCENT_TO_COMBINING: phf::Map<char, char> = {};\n\n",
        tex_acc_to_comb.build()
    ).unwrap();

    let mut comb_to_tex_acc = phf_codegen::Map::<char>::new();
    if let Some(r2ta) = dict.get("Roman to TeX Accents").and_then(|v| v.as_dictionary()) {
        for (k, v) in r2ta {
            if let (Some(k_ch), Some(v_str)) = (k.chars().next(), v.as_string()) {
                comb_to_tex_acc.entry(k_ch, &format!("{:?}", v_str));
            }
        }
    }
    write!(
        &mut f,
        "pub static COMBINING_TO_TEX_ACCENT: phf::Map<char, &'static str> = {};\n\n",
        comb_to_tex_acc.build()
    ).unwrap();

    let include_dir = repo_root.join("Sources").join("CFolioCore").join("include");
    fs::create_dir_all(&include_dir).expect("Failed to create CFolioCore include directory");
    let output_file = include_dir.join("folio_core.h");

    let mut config = cbindgen::Config::from_file(Path::new(&crate_dir).join("cbindgen.toml"))
        .unwrap_or_default();

    config.export.include.extend([
        "BibFtsIndex".to_string(),
        "bib_fts_open".to_string(),
        "bib_fts_open_with_options".to_string(),
        "bib_fts_set_memory_limits".to_string(),
        "bib_fts_close".to_string(),
        "bib_fts_index_document".to_string(),
        "bib_fts_batch_index".to_string(),
        "bib_fts_remove_document".to_string(),
        "bib_fts_clear".to_string(),
        "bib_fts_set_meta".to_string(),
        "bib_fts_get_meta".to_string(),
        "bib_fts_batch_index_incremental".to_string(),
        "BibIncrementalStats".to_string(),
        "bib_fts_search".to_string(),
    ]);

    config.export.exclude.extend([
        "sqlite3_open_v2".to_string(),
        "sqlite3_close_v2".to_string(),
        "sqlite3_errmsg".to_string(),
        "sqlite3_exec".to_string(),
        "sqlite3_prepare_v2".to_string(),
        "sqlite3_step".to_string(),
        "sqlite3_finalize".to_string(),
        "sqlite3_bind_text".to_string(),
        "sqlite3_bind_int".to_string(),
        "sqlite3_bind_int64".to_string(),
        "sqlite3_column_text".to_string(),
        "sqlite3_column_double".to_string(),
        "sqlite3_column_int64".to_string(),
        "sqlite3_reset".to_string(),
        "sqlite3_clear_bindings".to_string(),
        "sqlite3_free".to_string(),
        "Sqlite3".to_string(),
        "Sqlite3Stmt".to_string(),
    ]);

    cbindgen::Builder::new()
        .with_crate(&crate_dir)
        .with_config(config)
        .generate()
        .expect("Unable to generate C bindings with cbindgen")
        .write_to_file(&output_file);
}
