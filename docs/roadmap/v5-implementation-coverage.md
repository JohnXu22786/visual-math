# V5 implementation coverage baseline

This document records the repository baseline for the V5 work plan. It is an
audit, not a claim that every listed workflow has passed end-to-end acceptance.
The inventory contains 72 2D entries and 74 3D entries (146 total). Eleven
entries describe a shared or repeated behavior across the two modes, leaving
135 mode-specific tool definitions. Repeated labels remain listed in both
mode inventories because their mode-specific behavior must be tested twice.

## Evidence labels

- **Present** means a source path or test currently implements or exercises the
  named behavior. It does not imply every edge case has been accepted.
- **Gap** means the named user workflow is not currently provided by the
  built-in workspace or lacks an implementation path in the audited source.
- **Unverified** means code exists, but current tests do not prove the complete
  user workflow and its persisted result.

The authoritative acceptance result for each item is still pending. Existing
test files below are implementation evidence and starting points, not evidence
that all listed cases passed in this audit.

## Workspace, public API, and storage baseline

| Area | Current baseline | Evidence | V5 acceptance gap |
| --- | --- | --- | --- |
| Workspace shell | `MathDrawingPage` owns the formula editor and 2D/3D workspace; it exposes the existing view and canvas controls. | `lib/src/pages/math_drawing_page.dart`; `test/pages/content/math_drawing_page_test.dart`; `test/widgets/math_workspace_layout_test.dart` | The V5 persistent lower panel, mutually exclusive panel sections, per-mode remembered height/state, and minimum usable canvas area are not yet the acceptance target of the current shell. |
| 2D panel | `MathCanvas` exposes plot analysis and view/display controls, including zero/extrema toggles, axes/grid, and standard view. | `lib/src/widgets/math_canvas.dart`; `test/widgets/plot_tools_test.dart`; `test/widgets/math_canvas_test.dart` | The listed 2D construction, media, measurement, transform, and interactive-object tools are not present as a unified mode-specific toolbox. Existing analysis controls do not satisfy the broader inventory. |
| 3D panel | `Math3DToolbar` groups `ConstructionTool` values and supplies tool prompts; construction and object-action dispatch live in the 3D canvas/page. | `lib/src/models/math_3d_tool.dart`; `lib/src/models/math_3d_construction.dart`; `lib/src/widgets/math_3d_toolbar.dart`; `test/widgets/math_3d_toolbar_test.dart`; `test/models/math_3d_construction_test.dart` | Presence in an enum, toolbar, or construction state is not proof that each tool completes valid, invalid, and dependent-object workflows in the UI. Per-tool acceptance is pending. |
| Public API and host composition | Public package exports include `MathDrawingPage`, `MathDrawingController`, standalone canvases, editor/keyboard widgets, models, and 3D tools. Hosts can compose widgets and supply callbacks/overlays. | `README.md`; `lib/visual_math.dart`; `test/public_api_compatibility_test.dart`; `examples/sdk_consumer/` | Preserve current exports, host-owned callbacks and custom overlay composition while changing the default page. Re-run the independent consumer example and API compatibility test after integration. |
| Drawing persistence | `.vm` v1 JSON stores formulas, parameters, view state, 2D viewport/display state, 3D camera/scene, object IDs and construction relationships. Native files and web IndexedDB backends implement the document store. | `docs/persistence/vm-format-v1.md`; `lib/src/models/math_drawing_storage.dart`; `lib/src/models/math_drawing_storage_native.dart`; `lib/src/models/math_drawing_storage_web.dart`; `test/pages/math_drawing_persistence_test.dart`; `test/models/math_drawing_storage_test.dart` | New dynamic objects and table/data/media state are not represented in the current described v1 surface. Extend compatibly, preserve unknown extensions, and verify round-trip and legacy restore before calling this complete. |

## 2D inventory (72 entries)

Every row below maps all entries from the V5 checklist to an implementation
evidence group. `Gap` identifies the absent built-in workflow; `Unverified`
identifies code with incomplete user-flow evidence.

| Group and entries | Baseline status and evidence | Repeatable acceptance steps |
| --- | --- | --- |
| Basic (7): move; point; slider; intersection; extremum point; zero point; best-fit line | **Partial / Gap.** The plot has characteristic zero/extremum display and parameter controls. It does not provide the complete listed interactive object/tool set. Evidence: `math_canvas.dart`, `math_parameter_controls.dart`, `test/widgets/math_canvas_test.dart`. | In 2D, create a formula and parameter; create or reveal each listed result; change the source/parameter and drag the relevant object; check plot and formula/table dependents; save, reopen, and compare. Record unsupported actions as gaps. |
| Edit (6): select object; move view; delete; show/hide label; show/hide object; copy style | **Partial / Gap.** Canvas pan/zoom exists, but the complete object editing tool flow is not present. | Create two different objects; select, move, hide/show, delete, and copy style where available. Confirm selection and dependencies after each action, then save/reopen. |
| Media (2): image; text | **Gap.** No built-in 2D image/text object workflow is evidenced in the audited 2D canvas. | Insert a local image and text; position and edit each; verify bounds, visibility, selection, undo/redo, and save/reopen. |
| Measurement (5): angle; distance/length; area; fixed angle; slope | **Gap.** No 2D measurement toolbox is evidenced. | Create representative points/segments/polygon; measure each value; change source geometry and confirm live update; try degenerate inputs; save/reopen. |
| Points (8): point; intersection; point on object; attach/detach; extremum point; zero point; complex point; list | **Partial / Gap.** Characteristic point detection is available for display; persistent editable point objects, attachment, complex points, and point lists are not evidenced. | Exercise each point type on valid and invalid inputs; move source geometry; confirm attachment/dependency behavior and persistence. |
| Construction (7): midpoint/center; perpendicular; perpendicular bisector; parallel; angle bisector; tangent; locus | **Gap.** No matching 2D construction tool set is exposed by the current built-in canvas toolbox. | Select source objects in the specified order; check prompt and result; test parallel/coincident/no-solution cases; move a source and verify dependent output; save/reopen. |
| Lines (8): segment; line; ray; vector; fixed-length segment; equal vector; polar/diameter; polyline | **Gap.** The 2D plot does not currently expose these object constructions. | Construct each item with valid sources; move endpoints and verify constraints/dependencies; test invalid and degenerate selections; save/reopen. |
| Polygons (4): polygon; regular polygon; vector polygon; rigid polygon | **Gap.** No 2D polygon construction workflow is evidenced. | Build each polygon from its prescribed inputs; drag a defining point; verify shape, constraints, labels, and persisted reconstruction. |
| Circles (9): center and point; radius and center; semicircle; center and radius; three points; arc; circumcircle arc; circular sector; circumcircle sector | **Gap.** No 2D circle/arc construction menu is evidenced. | Build each circle/arc/sector; test collinear or coincident inputs and multi-solution behavior; edit source points; verify measurement and persistence. |
| Conics (4): ellipse; conic; parabola; hyperbola | **Gap.** Formula plotting supports curves, but the listed editable conic construction tools are not evidenced. | Construct each conic from its stated inputs; verify geometry and invalid-input handling; move inputs and save/reopen. |
| Transformations (6): axial reflection; central symmetry; translation; rotation; dilation; inversion | **Gap.** No 2D object transform toolbox is evidenced. | Transform a point and a polygon with each operation; verify output, source linkage, degenerate parameters, undo/redo, and persistence. |
| Other (6): pen; freehand recognition; relation check; button; checkbox; input box | **Gap.** No 2D interactive media/control workflow is evidenced. | Add each interactive item; bind it to a parameter or visibility/action; exercise valid and invalid input; save/reopen and confirm binding. |

## 3D inventory (74 entries)

All 74 entries have a `ConstructionTool`/`ToolInfo` group mapping in the
current source. That is **Present** for catalog and panel wiring only; actual
workflow coverage remains **Unverified** unless a targeted test proves the
named interaction. Use the evidence column to locate the nearest tests.

| Group and entries | Baseline evidence | Repeatable acceptance steps |
| --- | --- | --- |
| Basic (8): move; point; pyramid; cube; sphere (center and point); three-point plane; intersection curve; unfold net | **Unverified.** `math_3d_tool.dart`, `math_3d_construction.dart`; `test/widgets/math_canvas_3d_test.dart`, `test/models/math_3d_construction_test.dart`. | Select tool; complete its prompt sequence on valid objects; verify resulting type/geometry; drag a dependency; cancel/reselect; try invalid input; save/reopen and compare. |
| Edit (4): show/hide label; show/hide object; delete; view direction | **Unverified.** Same catalog and canvas paths; toolbar tests cover catalog/selection behavior, not every object result. | Apply each command to a selected object/scene; check observable state and selection; undo where available; save/reopen. |
| Points (5): point; intersection; midpoint/center; point on object; attach/detach | **Unverified.** `ConstructionTool` catalog and construction state; 3D construction and point-edit tests. | Create/select supported source objects; run each point workflow; drag source and target; verify attachment and dependent values; test no intersection and invalid target; save/reopen. |
| Lines and polygons (11): segment; fixed-length segment; line; ray; vector; polygon; regular polygon; perpendicular line; parallel line; angle bisector; tangent line | **Unverified.** Construction dispatch and 3D geometry tests. | Complete each ordered input sequence; inspect output kind and constraints; test parallel/coincident/degenerate sources; drag a source; save/reopen. |
| Solids (12): pyramid; prism; tetrahedron; cube; sphere (center and point); sphere (center and radius); cone; cylinder; extruded cone; extruded prism; unfold net; surface of revolution | **Unverified.** Construction dispatch, scene model, 3D scene and geometry tests. | Create each solid or surface; inspect mesh/scene output and dimensions; modify inputs; test zero/invalid dimensions; verify dependent recompute and persistence. |
| Planes (4): three-point plane; plane; parallel plane; perpendicular plane | **Unverified.** Construction dispatch and plane-related scene tests. | Create each plane from valid source geometry; test collinear or incompatible sources; move a defining object; verify plane relation and saved reconstruction. |
| Circles (7): axis and point; center/normal/radius; three points; arc; circumcircle arc; circular sector; circumcircle sector | **Unverified.** The seven plan entries map to the 3D circle catalog and construction paths; a standalone `circle` catalog value also exists but is not an additional V5 checklist entry. | For each of the seven listed entries, create from valid source objects; test collinear/coincident inputs; drag sources; verify resulting curve and persistence. |
| Curves (6): ellipse; conic; parabola; hyperbola; locus; intersection curve | **Unverified.** Construction dispatch and `test/models/math_3d_construction_test.dart`, `test/models/math_3d_construction_geometry_test.dart` (where present). | Create each curve; inspect geometry and source links; exercise non-intersecting/degenerate inputs; move dependencies; save/reopen. |
| Transformations (6): reflection in plane; central symmetry; rotation; translation; dilation; axial symmetry | **Unverified.** Construction dispatch and scene object model tests. | Transform representative point/line/solid; verify transformed geometry, source linkage, angle/scale parameters and invalid cases; save/reopen. |
| Measurement (4): angle; distance/length; area; volume | **Unverified.** Construction dispatch and geometry tests. | Measure suitable point/line/plane/solid combinations; verify units/value updates after a source move; test insufficient and degenerate selections; save/reopen. |
| Other (4): rotate view; pan view; copy style; text | **Unverified.** Toolbar and canvas gesture tests cover view interaction; text/style result workflows need direct proof. | Rotate and pan without changing scene geometry; copy style between different objects; create/edit text; check selection and persistence. |
| Special lines (3): equal vector; polyline; polar/diameter | **Unverified.** Catalog and construction dispatch. | Construct each from valid sources; check vector equality/polyline vertices/polar or conjugate diameter result; test invalid source types; move dependencies and save/reopen. |

### Inventory count note

The plan's group counts sum to 72 for 2D and 74 for 3D. The 146 inventory
entries include shared concepts in both modes; collapsing eleven shared/common
entries yields the stated 135 mode-specific tools. The mode tables intentionally
retain shared entries for independent acceptance. The 3D circle checklist has
seven items; the implementation also has a `circle` catalog value that is not
an additional entry in that checklist. Do not silently remove repeated entries
from acceptance coverage.

## Acceptance recording

For each table row, attach an issue or test reference and record: runtime/build
target, mode, viewport size, tool/panel selection, source inputs, expected
result, observed result, invalid-input case, dependency update, and save/reopen
result. A source declaration or toolbar tile alone is not a pass. Run the
targeted existing test first, then add a focused test when it cannot demonstrate
the observable workflow. Keep unsupported items as explicit gaps until the
implementation and its acceptance evidence both exist.
