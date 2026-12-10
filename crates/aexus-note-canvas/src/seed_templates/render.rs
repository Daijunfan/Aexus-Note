//! Preserves buildMxFileXML's cell order, wrapper form, geometry and whitespace.
use std::collections::BTreeMap;

use super::data::Specification;
use crate::xml::escape_attribute as escape;

const EDGE_STYLE: &str = "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;";

pub(super) fn xml(spec: &Specification, note_ids: &BTreeMap<String, String>) -> String {
    let mut cells = vec![
        "        <mxCell id=\"0\" />".to_owned(),
        "        <mxCell id=\"1\" parent=\"0\" />".to_owned(),
    ];
    for module in spec.modules {
        let cell_id = escape(module.cell_id);
        let label = escape(module.label);
        let font_color = if module.fill == "#1E293B" { "#FFFFFF" } else { "#0F172A" };
        let style = escape(&format!(
            "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor={};strokeColor={};fontColor={font_color};strokeWidth=2;fontSize=13;fontFamily=PingFang SC;spacing=8;",
            module.fill, module.stroke
        ));
        let [x, y, width, height] = module.rect;
        let geometry = format!("<mxGeometry x=\"{x}\" y=\"{y}\" width=\"{width}\" height=\"{height}\" as=\"geometry\" />");
        let cell = match note_ids.get(module.cell_id) {
            Some(note_id) => format!(
                "        <UserObject label=\"{label}\" aexusNoteId=\"{note_id}\" id=\"{cell_id}\">\n          <mxCell style=\"{style}\" vertex=\"1\" parent=\"1\">\n            {geometry}\n          </mxCell>\n        </UserObject>"
            ),
            None => format!(
                "        <mxCell id=\"{cell_id}\" value=\"{label}\" style=\"{style}\" vertex=\"1\" parent=\"1\">\n          {geometry}\n        </mxCell>"
            ),
        };
        cells.push(cell);
    }
    let edge_style = escape(EDGE_STYLE);
    for edge in spec.edges {
        let cell_id = escape(edge.cell_id);
        let label = escape(edge.label);
        let source = escape(edge.source);
        let target = escape(edge.target);
        cells.push(format!(
            "        <mxCell id=\"{cell_id}\" value=\"{label}\" style=\"{edge_style}\" edge=\"1\" parent=\"1\" source=\"{source}\" target=\"{target}\">\n          <mxGeometry relative=\"1\" as=\"geometry\" />\n        </mxCell>"
        ));
    }
    let page_name = escape(spec.page_name);
    let [page_width, page_height] = spec.page_size;
    let cells = cells.join("\n");
    format!(
        r#"<mxfile host="AexusNotes" version="32.7.4" type="device">
  <diagram id="page-1" name="{page_name}">
    <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="{page_width}" pageHeight="{page_height}" math="1" shadow="0">
      <root>
{cells}
      </root>
    </mxGraphModel>
  </diagram>
</mxfile>"#
    )
}
