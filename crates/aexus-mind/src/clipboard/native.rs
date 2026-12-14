//! XMind archive import/export metadata isolation helpers.
mod archive;
mod identity;
mod origins;
mod state;

use crate::model::Sheet;
use anyhow::Result;
use std::borrow::Cow;
use state::Groups;

pub(super) fn prepare(sheet: &mut Sheet) -> Result<()> {
    identity::prepare(sheet)?;
    // A restored same-name vendor field must never become a second live bridge.
    if sheet.extras.contains_key(state::CLONE) {
        let previous = state::take(&mut sheet.extras, "sheet");
        let vendor = sheet.extras.remove(state::CLONE);
        let (groups, origins) = previous.map_or_else(
            || (Groups::new(), None), |state| (state.groups, state.origins));
        state::install(&mut sheet.extras, groups, origins, vendor);
    }
    Ok(())
}

/// Only external XMind decoding may establish this import boundary.
pub(crate) fn archive_import(sheet: &mut Sheet) { archive::import(sheet); }
/// Borrow ordinary sheets; isolate native state before emitting content.json.
pub(crate) fn archive_export(sheet: &Sheet) -> Result<Cow<'_, Sheet>> { archive::export(sheet) }
