use super::*;
use proptest::prelude::*;
use serde_json::json;

fn places() -> Places {
    Places::new("/Users/me", "/var/folders/ab/cd/T/")
}

fn rule(value: Value) -> Result<Rule, Vec<String>> {
    parse_rule(&value, &places())
}

#[test]
fn places_find_the_var_folder_above_t() {
    let p = places();
    assert_eq!(p.tmpdir, "/var/folders/ab/cd/T");
    assert_eq!(p.var_folder, "/var/folders/ab/cd");
    assert_eq!(Places::new("/h", "/tmp/x").var_folder, "/tmp/x");
}

#[test]
fn ages_read_and_write_back() {
    for (text, secs) in [("30m", 1800), ("12h", 43_200), ("1d", 86_400), ("2w", 1_209_600)] {
        let age = parse_age(text).unwrap();
        assert_eq!(age.secs(), secs);
        assert_eq!(age_text(age), text);
    }
    assert_eq!(age_text(parse_age("14d").unwrap()), "2w");
    // Ten years, MAX_AGE, is the longest a Rule may wait.
    assert_eq!(parse_age("3650d").unwrap().secs(), MAX_AGE);
    for unit in AgeUnit::ALL {
        let text = format!("3{}", unit.letter());
        let age = parse_age(&text).unwrap();
        assert_eq!(age.secs(), 3 * unit.secs(), "{text}");
        assert_eq!(age_text(age), text);
        let fault = parse_age("1y").unwrap_err();
        assert!(fault.contains(unit.letter()) && fault.contains(unit.name()), "{fault}");
    }
    for bad in
        ["", "d", "1", "1y", "-1d", "0d", "1.5d", "3651d", "999999w", "99999999999999999999d"]
    {
        assert!(parse_age(bad).is_err(), "{bad}");
    }
}

#[test]
fn a_rule_round_trips_with_its_default_age_but_a_duplicate_id_is_refused() {
    let r = rule(json!({"id": "bk", "glob": "$TMPDIR/bk-*", "why": "test leftovers"})).unwrap();
    assert_eq!(r.min_age, ONE_DAY, "a missing Minimum age defaults to one day");
    assert_eq!(
        rule_json(&r),
        json!({"id": "bk", "glob": "$TMPDIR/bk-*", "min_age": "1d", "why": "test leftovers"}),
        "writing the Rule makes the default explicit"
    );
    let one = std::slice::from_ref(&r);
    assert_eq!(parse_list(&list_text(one), &places()).unwrap(), one, "one Rule round trips");
    let faults = parse_list(&list_text(&[r.clone(), r]), &places()).unwrap_err();
    assert_eq!(faults, ["two Rules have the id `bk`: rename one in the gist"], "duplicate id");
}

#[test]
fn any_depth_needs_a_marker() {
    let faults = rule(json!({"id": "t", "glob": "~/**/target", "why": "cargo"})).unwrap_err();
    assert!(faults[0].contains("names no marker"), "{faults:?}");
    rule(json!({"id": "t", "glob": "~/**/target", "marker": "Cargo.toml", "why": "cargo"}))
        .unwrap();
}

#[test]
fn every_fault_is_named_at_once() {
    let faults =
        rule(json!({"id": "Bad Id", "glob": "/etc/*", "min_age": "1y", "extra": 1})).unwrap_err();
    assert_eq!(faults.len(), 5, "{faults:?}");
}

#[test]
fn globs_that_reach_the_floor_are_refused() {
    for glob in [
        "/etc/x",
        "/tmp",
        "/tmp/",
        "/tmp/**",
        "/tmp/**/x",
        "/tmp/a/x*",
        "/private/tmp/x",
        "~/*",
        "~/Developments",
        "~/Library/*",
        "~/Library/Caches",
        "$TMPDIR",
        "$VARFOLDER/*",
        "$VARFOLDER/T",
        "~/a/../b",
        "~/a//b",
        "~/a/**",
        "~/a**b/c",
    ] {
        assert!(compile(glob, &places()).is_err(), "{glob}");
    }
    for glob in [
        "~/Developments/**/target",
        "~/**/target",
        "~/Library/Caches/go-build",
        "~/Library/Application Support/Type4Me",
        "$TMPDIR/bk-*",
        "$VARFOLDER/X/com.google.Chrome.code_sign_clone/*",
        "/tmp/tide-xcode-project.*",
        "/tmp/x",
    ] {
        assert!(compile(glob, &places()).is_ok(), "{glob}");
    }
}

#[test]
fn globs_match_paths() {
    let g = compile("~/**/target", &places()).unwrap();
    assert!(path_matches(&g, "/Users/me/dev/a/target"));
    assert!(path_matches(&g, "/Users/me/target"));
    assert!(!path_matches(&g, "/Users/me/dev/a/target/x"));
    assert!(!path_matches(&g, "/Users/meow/target"));
    let g = compile("$TMPDIR/bk-*-test", &places()).unwrap();
    assert!(path_matches(&g, "/var/folders/ab/cd/T/bk-1-test"));
    assert!(path_matches(&g, "/var/folders/ab/cd/T/bk--test"));
    assert!(!path_matches(&g, "/var/folders/ab/cd/T/bk-1-tests"));
    let g = compile("~/Library/Caches/go-build", &places()).unwrap();
    assert!(path_matches(&g, "/Users/me/Library/Caches/go-build"));
    let g = compile("/tmp/tide-xcode-project.*", &places()).unwrap();
    assert_eq!(g.base, "/private/tmp");
    assert!(path_matches(&g, "/private/tmp/tide-xcode-project.Ab12"));
    assert!(!path_matches(&g, "/tmp/tide-xcode-project.Ab12"));
}

#[test]
fn the_floor() {
    let p = places();
    for kept in [
        "/",
        "/etc/hosts",
        "/Users/me",
        "/Users/me/Developments",
        "/Users/me/Library",
        "/Users/me/Library/Caches",
        "/Users/meow/a/b",
        "/var/folders/ab/cd",
        "/var/folders/ab/cd/T",
        "/var/folders/ab/other/T/x",
        "/Users/me/a/../b",
        "/private/tmp",
        "/tmp/x",
    ] {
        assert!(floor(kept, &p).is_some(), "{kept}");
    }
    for judged in [
        "/Users/me/a/b",
        "/Users/me/Library/Caches/x",
        "/var/folders/ab/cd/T/bk-1",
        "/private/tmp/tide-xcode-project.Ab12",
    ] {
        assert_eq!(floor(judged, &p), None, "{judged}");
    }
}

#[test]
fn any_depth_skips_library_trash_and_git() {
    let p = places();
    let home = compile("~/**/node_modules", &p).unwrap();
    assert!(skipped("/Users/me", "Library", &home, &p));
    assert!(skipped("/Users/me", ".Trash", &home, &p));
    assert!(skipped("/Users/me/x", ".git", &home, &p));
    assert!(!skipped("/Users/me", "Developments", &home, &p));
    assert!(!skipped("/Users/me/x", "Library", &home, &p));
    let lib = compile("~/Library/Developer/**/DerivedData", &p).unwrap();
    assert!(!skipped("/Users/me", "Library", &lib, &p));
}

#[test]
fn a_walk_reaches_a_match_only_through_directories_it_goes_into() {
    let p = places();
    let home = compile("~/**/node_modules", &p).unwrap();
    assert!(reached(&home, "/Users/me/dev/a/node_modules", &p));
    assert!(!reached(&home, "/Users/me/dev/a/node_modules/x", &p));
    assert!(!reached(&home, "/Users/me/Library/x/node_modules", &p));
    assert!(!reached(&home, "/Users/me/.Trash/node_modules", &p));
    assert!(!reached(&home, "/Users/me/dev/.git/x/node_modules", &p));
    assert!(!reached(&home, "/Users/other/node_modules", &p));
    let lib = compile("~/Library/Developer/**/DerivedData", &p).unwrap();
    assert!(reached(&lib, "/Users/me/Library/Developer/Xcode/DerivedData", &p));
    let tmp = compile("$TMPDIR/go-build*", &p).unwrap();
    assert!(reached(&tmp, "/var/folders/ab/cd/T/go-build123", &p));
    assert!(!reached(&tmp, "/var/folders/ab/cd/T/x/go-build123", &p));
}

proptest! {
    // A name with no wildcard matches only itself, and `*` matches every name.
    #[test]
    fn literal_and_star(name in "[a-z.-]{0,12}", other in "[a-z.-]{0,12}") {
        let n: Vec<char> = name.chars().collect();
        let o: Vec<char> = other.chars().collect();
        prop_assert_eq!(name_matches(&pieces(&name), &o), name == other);
        prop_assert!(name_matches(&[Piece::Many], &n));
    }

    // Whatever the path, the floor keeps it unless it is two names deep in
    // the home directory (three in ~/Library) or in the var folder.
    #[test]
    fn floor_keeps_shallow_paths(names in proptest::collection::vec("[a-zA-Z]{1,5}", 0..4)) {
        let p = places();
        let path = if names.is_empty() { p.home.clone() } else { format!("{}/{}", p.home, names.join("/")) };
        let deep = names.len() >= 2 && !(names[0] == "Library" && names.len() < 3);
        prop_assert_eq!(floor(&path, &p).is_none(), deep);
    }
}

#[test]
fn any_depth_does_not_go_into_hidden_directories() {
    let p = places();
    let home = compile("~/**/node_modules", &p).unwrap();
    assert!(skipped("/Users/me", ".pi", &home, &p));
    assert!(skipped("/Users/me/dev/a", ".venv", &home, &p));
    assert!(!reached(&home, "/Users/me/.pi/agent/releases/1/node_modules", &p));
    assert!(!reached(&home, "/Users/me/dev/a/.venv/lib/x/node_modules", &p));
    assert!(reached(&home, "/Users/me/dev/a/node_modules", &p));
    let venv = compile("~/**/.venv", &p).unwrap();
    assert!(reached(&venv, "/Users/me/dev/a/.venv", &p), "a hidden Match is still found");
    let inside = compile("~/.cache/**/node_modules", &p).unwrap();
    assert!(!skipped("/Users/me", ".cache", &inside, &p), "a glob that starts inside it goes in");
    assert!(skipped("/Users/me/.cache/x", ".y", &inside, &p));
}

#[test]
fn a_marker_is_one_file_or_a_list_of_which_one_must_be_there() {
    let one = rule(json!({"id": "a", "glob": "~/**/target", "marker": "Cargo.toml", "why": "w"}))
        .unwrap();
    assert_eq!(one.marker, ["Cargo.toml"]);
    assert_eq!(rule_json(&one)["marker"], "Cargo.toml");
    let locks = json!(["package-lock.json", "pnpm-lock.yaml"]);
    let many =
        rule(json!({"id": "b", "glob": "~/**/node_modules", "marker": locks, "why": "w"})).unwrap();
    assert_eq!(many.marker, ["package-lock.json", "pnpm-lock.yaml"]);
    assert_eq!(rule_json(&many)["marker"], locks);
    assert_eq!(rule(rule_json(&many)).unwrap(), many);
    for bad in [json!([]), json!(["a/b"]), json!([""]), json!(3), json!([1])] {
        let faults =
            rule(json!({"id": "c", "glob": "~/**/x", "marker": bad, "why": "w"})).unwrap_err();
        assert!(faults.iter().any(|f| f.contains("has the marker")), "{bad}: {faults:?}");
    }
}

#[test]
fn every_root_starts_a_glob_at_its_place() {
    let p = places();
    for root in Root::ALL {
        // `/tmp/` holds one level of entries; the others any depth.
        let below = if root == Root::SharedTmp { "" } else { "/a/b" };
        let g = compile(&format!("{}{below}/x*", root.name()), &p).unwrap();
        assert_eq!(g.base, format!("{}{below}", p.of(root)));
        let fault = compile("/a/b/x*", &p).unwrap_err();
        assert!(fault.contains(&format!("`{}/`", root.name())), "{fault}");
    }
    assert!(compile("$TMPDIRX/a/b/x*", &p).is_err());
    assert!(compile("~x/a/b/x*", &p).is_err());
}

#[test]
fn a_rule_names_the_fault_in_each_invalid_field() {
    for (said, fault) in [
        (json!({"why": " "}), "the Rule `bk` says no `why`"),
        (json!({"why": 3}), "a Rule's `why` is text: got `3`"),
        (json!({"min_age": 3, "why": "w"}), "the min_age `3`: write it as text like `1d`"),
        (
            json!({"unless_running": ["cargo", " "], "why": "w"}),
            r#"the Rule `bk` has `" "` in `unless_running`"#,
        ),
        (
            json!({"unless_installed": [42], "why": "w"}),
            "the Rule `bk` has `42` in `unless_installed`",
        ),
        (
            json!({"unless_running": "cargo", "why": "w"}),
            r#"the Rule `bk`'s `unless_running` is a list of names: got `"cargo"`"#,
        ),
    ] {
        let mut value = json!({"id": "bk", "glob": "$TMPDIR/bk-*"});
        value.as_object_mut().unwrap().extend(said.as_object().unwrap().clone());
        let faults = rule(value).unwrap_err();
        assert_eq!(faults.len(), 1, "{fault}: {faults:?}");
        assert!(faults[0].contains(fault), "{fault}: {faults:?}");
    }
}

#[test]
fn a_list_that_is_not_json_is_refused() {
    let faults = parse_list("{\"rules\": [", &places()).unwrap_err();
    assert_eq!(faults.len(), 1, "{faults:?}");
    assert!(faults[0].starts_with(&format!("the Rule list in the gist's {FILE} is not JSON")));
}

#[test]
fn a_gist_without_a_rules_array_shows_how_to_fix_it() {
    for text in ["{}", r#"{"rules":{}}"#] {
        let faults = parse_list(text, &places()).unwrap_err();
        assert_eq!(faults.len(), 1, "{text}: {faults:?}");
        assert!(
            faults[0].contains(&format!("{FILE} is not an object with a `rules` list")),
            "{faults:?}"
        );
        assert!(faults[0].contains(r#"`{"rules": []}`"#), "{faults:?}");
    }
}

#[test]
fn a_rule_that_is_not_an_object_is_refused() {
    let faults = rule(json!("bk")).unwrap_err();
    assert_eq!(faults.len(), 1, "{faults:?}");
    assert!(faults[0].starts_with("a Rule is a JSON object with the keys id, "), "{faults:?}");
    assert!(faults[0].ends_with("got `\"bk\"`"), "{faults:?}");
}
