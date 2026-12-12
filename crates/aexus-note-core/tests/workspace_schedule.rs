use aexus_note_core::{AexusStore, Result};
use chrono::{Local, TimeZone};
use serde_json::json;

#[test]
fn deadline_edits_keep_timeline_and_calendar_consistent() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let start = uuid::Uuid::new_v4().to_string().to_uppercase();
    let end = uuid::Uuid::new_v4().to_string().to_uppercase();
    let db = store.execute("workspace.database.create", json!({
        "title":"Schedule",
        "properties":[{"id":start,"type":"date","name":"Start"},{"id":end,"type":"date","name":"End"}],
        "advancedConfig":{"timelineStartPropertyId":start,"timelineEndPropertyId":end},
    }))?;
    let row = store.execute(
        "workspace.item.create",
        json!({"databaseId":db["id"],"title":"Review"}),
    )?;
    let id = row["id"].as_str().unwrap();
    let day = |d| {
        Local
            .with_ymd_and_hms(2026, 8, d, 0, 0, 0)
            .unwrap()
            .timestamp() as f64
    };
    store.execute(
        "workspace.timeline.update",
        json!({"itemId":id,"startDate":day(5),"endDate":day(8)}),
    )?;
    for (deadline, expected_start) in [(10, 5), (2, 2), (6, 6)] {
        let due = day(deadline) + 3600.;
        let saved = store.execute(
            "workspace.item.update",
            json!({"id":id,"dueDate":due,"hasTime":true}),
        )?;
        assert_eq!(saved["dueDate"], due);
        assert_eq!(saved["hasTime"], true);
        assert_eq!(
            saved["propertyValues"][&start]["date"]["_0"],
            day(expected_start)
        );
        assert_eq!(saved["propertyValues"][&end]["date"]["_0"], day(deadline));
        let current = store.execute("workspace.database.get", json!({"id":db["id"]}))?;
        let span = &current["advancedConfig"]["timelineSpansByKey"][id];
        assert_eq!(span["startDate"], day(expected_start));
        assert_eq!(span["endDate"], day(deadline));
    }
    let manually_edited = store.execute(
        "workspace.item.update",
        json!({"id":id,"dueDate":day(12),"propertyValuesPatch":{&end:{"date":{"_0":day(15)}}}}),
    )?;
    assert_eq!(
        manually_edited["propertyValues"][&end]["date"]["_0"],
        day(15)
    );
    let cleared = store.execute(
        "workspace.item.update",
        json!({"id":id,"dueDate":null,"hasTime":false}),
    )?;
    assert_eq!(cleared["propertyValues"][&end]["date"]["_0"], day(15));
    let current = store.execute("workspace.database.get", json!({"id":db["id"]}))?;
    assert!(current["advancedConfig"]["timelineSpansByKey"]
        .get(id)
        .is_none());
    Ok(())
}

#[test]
fn timeline_moves_and_resizes_keep_the_deadline_local_time() -> Result<()> {
    let mut store = AexusStore::open(":memory:")?;
    let db = store.execute("workspace.database.create", json!({"title":"Calendar"}))?;
    let local = |day, hour, minute| {
        Local
            .with_ymd_and_hms(2026, 3, day, hour, minute, 0)
            .unwrap()
            .timestamp() as f64
    };
    let row = store.execute(
        "workspace.item.create",
        json!({
            "databaseId":db["id"], "title":"Meeting", "hasTime":true, "dueDate":local(7,15,45),
        }),
    )?;
    let id = row["id"].as_str().unwrap();
    // This crosses the spring offset change in America/New_York.
    for day in [8, 11] {
        let saved = store.execute(
            "workspace.timeline.update",
            json!({
                "itemId":id, "startDate":local(8,0,0), "endDate":local(day,0,0),
            }),
        )?;
        assert_eq!(saved["dueDate"], local(day, 15, 45));
        assert_eq!(saved["hasTime"], true);
        let db = store.execute("workspace.database.get", json!({"id":db["id"]}))?;
        assert_eq!(
            db["advancedConfig"]["timelineSpansByKey"][id],
            json!({
                "startDate":local(8,0,0), "endDate":local(day,0,0),
            })
        );
    }
    Ok(())
}
