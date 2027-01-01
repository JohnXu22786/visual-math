# Workspace acceptance checklist

The [original inventory](v5-implementation-coverage.md) lists each requested
placement. Count repeated entries **within each mode**. In 2D, Basic repeats
point, intersection, extremum and zero. In 3D, Basic repeats point, pyramid,
cube, sphere, three-point plane, intersection curve and net. This gives
72 + 74 = 146 placements and 68 + 67 = 135 distinct tools. The original
two-point 3D circle remains available as an extra, bringing the displayed
total to 147 placements. Fit, zoom and plot are separate 2D shortcuts.

## How to check

Run `flutter test` in the package. The test names below can also be used
with `flutter test --plain-name`. The catalog checks are **catalog keeps
68 stable IDs and 72 grouped entry points** and **74 reference placements
plus the retained two-point circle**. Functional evidence follows separately.

A round trip below means encoding a drawing, decoding it and inspecting its
contents. File operations are exercised separately by **Save As switches
the active file only after success** and **reopening after Save respects
a newer stored version**. Transient selection, validation messages, relation
results and volume readouts need no saved object.

## 2D

| Tools | Input and expected result | Test name |
| --- | --- | --- |
| Move, point, slider | Create a slider and point on a phone, switch modes, place a spatial point with a mouse and reopen. Both points and the parameter remain. Dragging a point commits its final coordinates once. | phone tool selections survive switching views and reopening the drawing · move tool drags a hit point and commits once at gesture end |
| Select, pan, delete | Select a point, drag the view without editing it, delete it and reopen an empty scene. | selection and view pan leave the point intact until deletion |
| Copy style, labels, visibility | Copy a color between points, hide the target label and object, reopen and compare identities and coordinates. | style copy, label and visibility edits persist on the target alone |
| Point on object, complex point, list, midpoint, parallel, perpendicular, perpendicular bisector, angle bisector | Tap the origin on a horizontal line, or use points at (±3,0) and (0,3). Check projected points, line directions and references after reopening. | basic gestures reopen with live endpoints and complete paths |
| Attach/detach | Attach a point to a segment, reopen, drag and detach. Reopen again and check coordinates and cleared references. Reject a dependency cycle. | detaching a reopened point preserves its moved coordinates · attachment rejects a path that depends on the point |
| Segment, line, ray, vector, fixed segment, equal vector, polyline, polygon, regular, vector and rigid polygons | Tap endpoints or close at the first point. Resolve saved vertices, including the translated vector endpoint and six distinct regular vertices. | basic gestures reopen with live endpoints and complete paths · shared rigid polygon vertices move all polygons together |
| Intersection, zero, extremum, best fit, tangent, locus, polar, angle, distance, area, fixed angle, slope | Tap lines, points, circles, a point list or the graphs of x² and 100x. Undo, redo and resolve after reopening. Check zero and extremum coordinates, multiple intersections and live area. | all 31 advanced gestures commit their selected dependencies on a narrow canvas · tangents, polar and bounded intersections keep distinct real solutions · dragging a radius recomputes area through undo and restore |
| All nine circles, arcs and sectors, ellipse, five-point conic, parabola, hyperbola | Use radius 3, two endpoints, three points, foci, directrix or five samples. Reopen the result. Reject collinear inputs and negative radius. | all 31 advanced gestures commit their selected dependencies on a narrow canvas · circles copy distances and respect arc orientation · conics satisfy the defining points and reject degenerate input |
| Axial and central reflection, translation, rotation, dilation, inversion | Select a point and an axis, center or vector. Resolve saved geometry. Check singular inversion. | all 31 advanced gestures commit their selected dependencies on a narrow canvas · transforms use selected inputs and reject inversion at the center |
| Image, text | Cancel a picker, load a bounded image, resize after reopening. Edit and move a text label. | picker cancellation, bounded decode and restored image resizing · phone text editing and movement survive undo redo and reload |
| Pen, freehand, relation | Cancel one stroke, reload ink, close a quadrilateral and compare near-parallel and perpendicular segments. | ink cancels cleanly and a closed stroke becomes a polygon · relations respect angular tolerance and finite endpoints |
| Button, checkbox, input field | Bind a target, change visibility, reject invalid input and restore controls. | bound controls validate input and follow target visibility and deletion |

## 3D

**spatial constructions retain geometry through a document round trip** feeds
point sequences into the construction engine for 52 tools, including the
extra circle. It checks result kinds, mesh or curve vertices where applicable,
then compares geometry, labels and IDs after reopening. These are model tests.
They do not simulate picking each tool in the toolbar.

| Engine cases | Inputs and outputs |
| --- | --- |
| Point, point on object, midpoint, segment, fixed segment, line, ray, vector, equal vector, perpendicular, parallel, bisector | Origin and axis points two units away give points, directed lines or vectors. |
| Polygon, regular polygon, polyline, locus, area | Close a triangle at the origin or give the first edge of a regular polygon. Check mesh, path or area label. |
| Pyramid, prism, tetrahedron, cube, two sphere tools, cone, cylinder, two extrusion tools, surface of revolution | Use a triangular base and elevated vertex, a two-unit edge, or a profile around the z axis. Check solids, radii or surface meshes. |
| Three-point, general, parallel and perpendicular planes | Select axis points, a normal or a reference plane and direction. Compare all four coefficients. |
| Axis circle, normal circle, three-point circle, two-point circle, both arcs and both sectors | Select center, axis or triangle. Check sampled curves and triangulated sectors. |
| Ellipse, conic, parabola, hyperbola | Use foci and an off-axis point, five points on a circle or three defining points. Compare curve samples. |
| Plane, central and axial reflection, rotation, translation, dilation, angle, distance | Use orthogonal axes, a reference plane or a center. Check transformed coordinates or measurement labels. |

| Canvas cases | Input and expected result | Test name |
| --- | --- | --- |
| Move, attach/detach, copy style | Copy a color, attach a point to a line, reopen and detach. Moving a source updates restored dependents. | style and point attachment survive reopening before detachment · restored construction and attachment chains follow a moved point |
| Label visibility, object visibility, delete | Toggle labels and hide a point. Delete skips the hidden point until shown. | tool commands notify only when scene state changes · delete ignores a hidden point until it is shown again |
| Pan, rotate view, view direction | Drag to change target and angle, then choose the top view and reopen. | pan and rotate view tools change their respective camera axes |
| Intersection point and curve | Intersect a line and sphere for two points or two spheres for a curve on both surfaces. Disjoint spheres yield no curve. | created intersections rely on the object callback notification · intersecting spheres create a finite 3D curve from two taps · disjoint spheres explain the missing curve without a scene change |
| Tangent, polar | Select a circle and point. Check that the tangent is perpendicular to the radius and the polar has the expected offset. | tangent tool creates a line at a selected circle point · polar tool creates a finite line for a point inside a circle |
| Net, volume, text | Flatten a tetrahedron without changing edge lengths, measure a unit sphere (4.189), and reopen an annotation. | unfold action adds a planar net from a tapped tetrahedron · volume tool reports the measured sphere volume · text tool stores entered text at the tapped position |

## Workspace and limits

- At 412 × 892, inspect Formula, Tools, Table, Data and collapsed in light
  and dark for each mode. Check the selected Move tile and localized sphere
  row. The 20 phone captures are manual evidence with real fonts supplied
  to the test renderer. They are not automated pixel comparisons.
- **panel choice is retained per view and divider resizes it**, **short
  viewports suppress panel chrome before overflow** and **reserved formula
  row remains visible when keyboard opens** cover panel and keyboard behavior.
- **phone scroll reaches the final editable spatial column** scrolls from the
  header to edit z. **apply, undo, redo and restore linked worksheet fit**
  exercises the return path from Data.
- **custom 2D actions are mounted once in the tools panel** checks host
  composition. **legacy documents still decode and new content roundtrips
  deterministically** checks old files.
- **implicit slider drag previews then settles the contour** checks preview
  behavior. Timing on physical devices and screen-reader navigation require
  separate device checks. The phone test inspects selected-button semantics.
