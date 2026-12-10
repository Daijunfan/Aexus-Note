//! The six built-in templates from NoteRepository.swift, not sample user notes.
use rusqlite::Connection;
use serde_json::{json, Value};
use crate::{document, util, Result};

fn rich(paragraphs: &[(&str, &str)]) -> Value {
    json!({"richText":{"id":util::new_id(),"paragraphs":paragraphs.iter()
        .map(|(style,text)| document::paragraph(text,style)).collect::<Vec<_>>()}})
}

pub(crate) fn seed(conn: &Connection) -> Result<()> {
    let count: i64 = conn.query_row("SELECT COUNT(*) FROM templates WHERE is_built_in=1",[],|row| row.get(0))?;
    if count >= 6 { return Ok(()); }
    let specifications = [
        ("1","Meeting Notes","person.2.fill","Agenda, attendees, discussion notes, and action items.",
            vec![rich(&[("body","Meeting Notes"),("heading","Attendees"),("bulletList","Participant 1"),
                ("heading","Agenda & Decisions"),("body",""),("heading","Action Items"),("checklist","Follow up on next steps")])]),
        ("2","Daily Journal","sun.max.fill","Morning priorities, reflections, and gratitude.",
            vec![rich(&[("body","Daily Journal"),("heading","Top Priorities"),("checklist","Most important task today"),
                ("heading","Reflections"),("body","#journal")])]),
        ("3","Project Brief","doc.richtext.fill","Goals, milestones table, risks, and stakeholders.",
            vec![rich(&[("body","Project Brief"),("heading","Objective"),("body","Describe the core outcome and scope."),
                ("heading","Milestones")]),json!({"table":{"id":util::new_id(),"data":{"rows":[
                    ["Phase","Owner","Target"],["Discovery","TBD","Week 1"],["Launch","TBD","Week 4"]
                ],"hasHeaderRow":true}}})]),
        ("4","Cornell Notes","book.closed.fill","Cues, detailed lecture notes, and key summary.",
            vec![rich(&[("body","Cornell Notes"),("heading","Key Questions & Cues"),("bulletList","Core concept or question"),
                ("heading","Detailed Notes"),("body",""),("heading","Summary"),("blockQuote","Key takeaway in 2-3 sentences.")])]),
        ("5","Bug Report","ladybug.fill","Environment, repro steps, expected vs actual behavior.",
            vec![rich(&[("body","Bug Report"),("heading","Steps to Reproduce"),("numberedList","Open Aexus Notes"),
                ("heading","Expected vs Actual"),("body",""),("heading","Logs & Stack Trace"),("monostyled","// Paste diagnostic output here")])]),
        ("6","Weekly Review","calendar.badge.checkmark","Wins, lessons learned, and next week's focus.",
            vec![rich(&[("body","Weekly Review"),("heading","Highlights & Wins"),("bulletList","Key milestone achieved"),
                ("heading","Carry-Over Tasks"),("checklist","Plan next week's top 3 goals")])]),
    ];
    for (suffix,name,icon,description,segments) in specifications {
        super::store(conn,&json!({
            "id":format!("A0000000-0000-4000-8000-00000000000{suffix}"),
            "name":name,"icon":icon,"description":description,"isBuiltIn":true,
            "document":{"schemaVersion":1,"segments":segments},"attachments":[]
        }))?;
    }
    Ok(())
}
