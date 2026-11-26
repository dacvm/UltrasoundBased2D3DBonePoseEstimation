# Ultrasound Spatial Processing

## Short summary

This MATLAB tool combines tracked ultrasound images with CT-derived femur and tibia meshes. It places the images and bones in one reference frame, calculates the mesh intersections with the ultrasound planes, and opens an interactive browser for inspection and review.

The recommended entry point is `build_ultrasoundBone_intersectionData_poseModes.m`. Its configuration keeps file locations in `input` and `output`, while `pinSelection` and `bonePoseMode` are top-level settings. The script supports two acquisition types through `bonePoseMode`:

- `average`, `first`, or `last`: static mode with one selected pose per bone.
- `perDataRow`: kinematic mode with a pose for every synchronized acquisition row.

The browser can export approved snapshots or time frames for later processing. The retired snapshot-only script and configuration remain in `legacy/` and `configs/legacy/` for reference.

## Configuration files

`configs/ultrasoundBone_intersectionData_poseModesConfig.json` is a tracked template. The script reads a personal `.local.json` copy instead, which git ignores, so you can change inputs and settings without touching tracked files. Before the first run, copy the template once:

```matlab
copyfile('tools/ultrasoundSpatialProcessing/configs/ultrasoundBone_intersectionData_poseModesConfig.json', 'tools/ultrasoundSpatialProcessing/configs/ultrasoundBone_intersectionData_poseModesConfig.local.json')
```

The script stops with a "Local config not found" error if the local copy is missing. Edit and commit the template only when its content should change for everyone.

## Experiment setup

This workflow was developed for static and flexion knee-phantom experiments. A similar setup can be used with a cadaver leg. It requires femur and tibia bone pins with optical markers, a fixed reference rigid body, a tracked ultrasound probe, static snapshots or kinematic sequences, and a CT scan of the bones, pins, and markers.

Each Plus sequence file stores ultrasound images with tracked probe and reference poses. Its paired Qualisys CSV stores the reference pose and the raw labelled markers of each bone pin. fCal connects image coordinates to probe coordinates, while the processed CT data connects each bone mesh to its pin markers.

### Where each pose comes from

| Pose | Source |
| --- | --- |
| Probe and reference | QTM's 6DOF pose. Their QTM templates match the NDI tool files that fCal was calibrated with. |
| Bone pins | Our own fit, always: the CT marker centres are fitted onto the raw markers QTM measured in that CSV row (`helpers/estimatePinPoseFromMarkers.m`). There is no setting for this. |

The pin pose does not use QTM's 6DOF pose because QTM computes it by fitting a hand-entered marker template. If that template differs from the CT marker geometry, the bone is silently rotated: in the 2026-11-18 data a 3.8 mm template error rotated the femur 4.9°, which moved its surface 7–13 mm at the images. Fitting the CT centres directly makes the pin pose depend only on the CT model and the cameras, so the QTM pin template no longer matters. Marker labels must still match the CT marker names (`C_F_PRO_1` ↔ `C_F_PRO_1.stl`), because markers are paired by name.

## Required input data

### Ultrasound images and tracking data

Provide an acquisition root with separate source folders whose names contain `femur` or `tibia`:

```text
measurement_01/
+-- femur_medial/
|   +-- acquisition_001.mha
|   +-- acquisition_001.csv
|   +-- acquisition_002.mha   # Static mode only
|   +-- acquisition_002.csv   # Static mode only
+-- tibia_medial/
    +-- acquisition_001.mha
    +-- acquisition_001.csv
```

MHA and CSV names are sorted separately and paired by position. Every nonempty folder must contain equal numbers of both file types. Empty folders remain represented as empty result groups.

| Mode | `bonePoseMode` | Input contract per source folder |
| --- | --- | --- |
| Static | `average`, `first`, `last` | Zero or more pairs; every MHA contains exactly one packet and its CSV exactly one row. |
| Kinematic | `perDataRow` | At most one pair; the MHA packet count must equal the CSV row count. |

MHA packet `n` is coupled to CSV row `n` before validity checks. Every CSV must contain `B_N_REF`, `B_N_PRB` and the selected femur and tibia pin rigid bodies. For each selected pin it must also contain the raw marker columns `<label>_x`, `_y`, `_z` and `_res` (for example `C_F_PRO_1_x`), written by the acquisition app since November 2026. Older CSVs without them stop with an error naming the file. A pin pose needs all four markers in that row; otherwise the pose is invalid and its status says how many were visible.

Static mode omits packets with invalid probe or reference tracking and reduces only valid Qualisys reference/pin pairs. Kinematic mode preserves every time index; unusable images or transforms remain aligned with `isValid = false` and an explanatory status.

Normally the reference pose comes from the MHA packet. For an acquisition without a tracked reference, `T_ref_global_override` in the script can hold a finite 4-by-4 Reference-to-Tracker transform. This is not a JSON setting.

See the [Plus File Sequence documentation](https://pluslib.readthedocs.io/en/latest/file-formats/FileSequenceFile.html) for the MHA format.

### Ultrasound probe calibration

Provide an fCal/PLUS XML file containing exactly one `ImageToProbe` transform. The script uses its closest proper rotation for the rigid transform and its original column lengths for physical pixel spacing.

### Post-processed CT scan data

Provide a MAT file containing `bones` and `bonepins`, produced by the sibling [Knee Phantom Processing tool](../ctkneePostProcess/README.md). It supplies the CT meshes, anatomical bone frames, CT-side pin frames, and the CT marker centres (`marker_names`, `marker_centroids`) that the pin fit uses. Use data from the same physical pins and markers as the ultrasound experiment. The current model is `kneephantom_bones_and_bonepins_lsq.mat`, whose marker centres come from a least-squares sphere fit.

### Pose-mode configuration

Edit your local copy `configs/ultrasoundBone_intersectionData_poseModesConfig.local.json`:

| Setting | Meaning |
| --- | --- |
| `input.acquisitionDirectory` | Root containing the femur and tibia source folders. |
| `input.fcalConfigFilePath` | Directory containing the fCal XML file. |
| `input.fcalConfigFileName` | Filename of the fCal XML file. |
| `input.ctPostProcessedMatFilePath` | Directory containing the CT post-processing MAT file. |
| `input.ctPostProcessedMatFileName` | Filename of the CT post-processing MAT file. |
| `pinSelection.F` | Femur pin location, such as `PRO`. |
| `pinSelection.T` | Tibia pin location, such as `DIS`. |
| `bonePoseMode` | `average`, `first`, `last`, or `perDataRow`. |
| `qualityRule.maxMarkerResidualMm` | Largest allowed QTM marker residual in mm (agreed value `1.0`). Required. |
| `qualityRule.maxBodyResidualMm` | Largest allowed QTM 6DOF body residual in mm (agreed value `0.8`). Required. |
| `uncertaintyBand.confidence` | Confidence level of the bone-pose uncertainty band, strictly between 0 and 1 (agreed value `0.95`). Required. See [Bone-pose uncertainty band](#bone-pose-uncertainty-band). |
| `output.ultrasoundIntersectionOutputPath` | Existing directory initially opened by the review browser's export dialog. |

The pin selections imply the required CSV names. For example, `F = PRO` and `T = DIS` require `B_N_REF`, `B_N_PRB`, `C_F_PRO`, and `C_T_DIS`. The probe `B_N_PRB` is required because the quality rule checks it.

| `bonePoseMode` | Behavior |
| --- | --- |
| `average` | Static. Averages valid row-wise pin-to-reference poses: arithmetic translation mean and rotation-aware orientation mean. |
| `first` | Static. Uses each bone's earliest valid pose by CSV timestamp across all source folders. |
| `last` | Static. Uses each bone's latest valid pose by CSV timestamp across all source folders. |
| `perDataRow` | Kinematic. Keeps each CSV row and matches it by source-folder, pair, and row indices. |

Directory paths may be absolute or relative. Relative paths resolve from the configuration file's directory, not MATLAB's current folder. The fCal and CT filenames are joined to their corresponding configured directories before the files and their extensions are validated. The configured output directory must already exist.

## Processing workflow

1. **Read and align pairs.** Find, sort, pair, and validate MHA/CSV files using the mode-specific rules. Check the QTM residuals of every CSV row against `qualityRule`.
2. **Place ultrasound planes.** Combine `ImageToProbe` with tracked probe and reference poses. Static mode omits unusable planes; kinematic mode preserves their rows and statuses.
3. **Load CT data.** Load `bones` and `bonepins`, then select the configured pins.
4. **Calculate bone poses.** Fit each pin's CT marker centres onto the row's measured markers, then express that pin pose relative to the reference. Reduce valid poses for `average`, `first`, or `last`, or retain the aligned series for `perDataRow`. Estimate how far each pose could plausibly be off (`uncertainty`).
5. **Calculate intersections.** Transform the matching CT mesh with `T_CT_ref`, intersect it with each finite image plane, and retain the raw result plus faces within 25 degrees of the probe-facing direction. Turn the pose's uncertainty into a depth band around the probe-facing line.
6. **Review results.** Use the established browser for static poses or the synchronized time-row browser for kinematic data.

After step 5 the script prints a QTM quality table: per source folder, the number of rows, how many are flagged by the marker rule, the body rule or a missing value, and the most frequent cause. It then prints one line per bone pose, and one line per bone summarising `markerCTFit` (see [Marker fit to the CT model](#marker-fit-to-the-ct-model)). Finally it prints the bone-pose uncertainty: the pooled marker noise per bone, and the median band width per source folder.

### QTM quality labels

QTM reports a residual per marker (how well the cameras agree on that marker) and per rigid body (how well its stored template fits the markers). The script compares both with the fixed limits in `qualityRule`. The rule is the same for every dataset and never names a measurement or a marker. Change the limits only for a reason about the measurement itself, never to make a dataset pass.

A **flagged** record is still used everywhere: it is averaged, intersected and exported like any other record. The label only tells you that the inputs behind it are less certain, so treat its result as indicative. A high marker residual usually means camera disagreement (noise), not a wrong marker position, which is why rows are labelled instead of removed.

`isValid` and `quality` answer different questions. `isValid` says whether a record could be computed at all. `quality` says whether the QTM data behind it can be trusted. Each record is labelled only by the bodies it depends on, so a noisy femur marker never flags a tibia image:

| Record | Bodies checked | CSV rows behind it |
| --- | --- | --- |
| Image plane | `B_N_REF`, `B_N_PRB` | its own row |
| Intersection | `B_N_REF`, `B_N_PRB`, that folder's bone pin | its own row |
| Bone pose | `B_N_REF`, that bone's pin | its own row (`first`, `last`, `perDataRow`) or all averaged rows (`average`) |

Every `quality` field has the same four parts:

| Field | Type | Meaning |
| --- | --- | --- |
| `passed` | logical | `true` when no CSV row behind the record was flagged. |
| `reasons` | 1 x I string | Readable problems, empty when passed. One row: for example `"C_F_PRO_4 marker residual 1.21 mm > 1.00 mm"`. Several rows: each problem once with its count, for example `"C_F_PRO_4 marker residual > 1.00 mm in 44 of 44 rows (max 1.32 mm)"`. |
| `rowsChecked` | scalar | Number of CSV rows the record is built from. |
| `rowsFlagged` | scalar | How many of those rows had at least one problem. |

A value exactly at a limit passes. A missing value (marker not tracked, or no body residual in the CSV) fails with its own reason. Older CSVs without residual columns are therefore flagged in every row.

### Marker fit to the CT model

Every bone pose also carries `markerCTFit`, and so does every intersection (the fit of its own CSV row, which the browser shows per row). It describes how well the pin markers QTM measured match the CT model:

| Field | Type | Meaning |
| --- | --- | --- |
| `rmsMm` | scalar | Overall gap between the CT marker centres and the measured markers after the fit (mm). |
| `markerResidualsMm` | 4 x 1 | Gap per marker, marker order 1-4 (mm). |
| `rotationDifferenceDeg` | scalar | Rotation between our pin pose (CT centres) and QTM's pin pose (QTM template), degrees; NaN if QTM had no pose. |

An averaged pose keeps the worst value over its rows: the maximum `rmsMm`, the maximum `rotationDifferenceDeg`, and the maximum of each marker in `markerResidualsMm`. Fields are `NaN` when no fit was possible.

`quality` and `markerCTFit` answer different questions:

- `quality` asks whether the cameras saw the markers clearly. It never looks at the CT, has agreed limits, and flags rows.
- `markerCTFit` asks whether the measured markers match the CT model, and whether QTM's template agrees with it. It only describes the pose and never flags, removes or weights anything, because no limit was agreed in advance.

Each can look fine while the other does not. A marker bent after the CT scan passes `quality` but raises `rmsMm`. A noisy marker can fail `quality` while still matching the CT shape.

`rotationDifferenceDeg` is also a quick check of which template QTM had loaded. It is the size of the single rotation from QTM's pin pose to ours, without direction and ignoring any shift. Expect about 0.4–0.8° for the 2026-11-19 measurements 05–07, because QTM still held the older (RANSAC) marker centres. Expect about 0.01° once the least-squares centres are loaded into QTM.

### Bone-pose uncertainty band

The bone pose is the reference the ultrasound line is judged against, but it is fitted from only four pin markers. A small marker error tilts the whole bone about its pin, and at the imaging sites, 150–200 mm away, that tilt moves the bone surface by millimetres. A single line hides this. The browser therefore shades a **band** around the probe-facing line: the area where the line could plausibly lie, with the confidence set in `uncertaintyBand.confidence`. An echo inside the band means the gap to the line is explained by the pose uncertainty; an echo outside it points to something else (mesh, ultrasound depth, or a pose error beyond the markers).

The band covers the pin pose only. The reference cancels out, because the image and the bone are both expressed relative to the same `ref` measurement. The probe pose, the fCal calibration, the CT segmentation and the speed of sound are not included.

**Step 1: how far the pose could wiggle** (`helpers/estimatePinPoseUncertainty.m`). A pose can wiggle in six ways: three shifts and three rotations, written as `[vx; vy; vz; wx; wy; wz]` in the convention of `stateVectorToTMatrix` (shift of a pivot in mm, rotation about it in rad, ref axes). The pivot is the centre of the four markers. One rule holds for every pose and every mode:

```text
covariance = fitCovariance + spreadCovariance
```

- `fitCovariance` = sigma² · inv(J'J). sigma is the marker noise, pooled from the marker-fit residuals of all rows behind the pose: sum of squared residuals / (6 · rows), since each fit of 4 markers uses 6 of its 12 coordinates for the pose. J says how far the four markers move per unit of each wiggle. Wiggles that barely move the markers, such as rotations of the small cluster, come out large. It is not divided by the number of rows, because most of the residual is a CT-to-marker mismatch that repeats in every row.
- `spreadCovariance` = how much the per-row poses scatter around the pose that is used. It is zero for a pose built from one row (`first`, `last`, `perDataRow`), so no mode needs special handling.

**Step 2: what that means in one image** (`functions/2D3Dintersection/computeIntersectionDepthBand.m`). The covariance is split into six independent wiggles (eigen-decomposition). The pose is pushed +1 and −1 standard deviation along each, and the mesh is intersected for each pushed pose (12 extra lines per image). In every column, half the difference between the +1 and −1 line is how far that wiggle moves the line. The six effects add as a root-sum-square, and the normal quantile of the confidence (1.96 for 0.95) gives the half width. The depth in a column is the shallowest probe-facing crossing. Columns where any of the lines is missing get no band, so the band is never guessed.

Typical full band widths in the 2026-11-19 measurements 05–07 are 2–5 mm, larger for the femur in m05 and at the lateral tibia.

## Running the project

1. Prepare the acquisition folders, fCal XML, and CT MAT file.
2. Edit `input`, `pinSelection`, `bonePoseMode`, and `output` in `configs/ultrasoundBone_intersectionData_poseModesConfig.local.json`.
3. Run from the project root:

   ```matlab
   run('tools/ultrasoundSpatialProcessing/build_ultrasoundBone_intersectionData_poseModes.m')
   ```

   From another current folder, pass the absolute script path.

4. Inspect the browser, mark acceptable records, and click **Export Selected**. MATLAB opens the save dialog in `output.ultrasoundIntersectionOutputPath` and suggests `validSnapshots_yyyyMMdd_HHmmss.mat`.

The script opens the browser in review mode and leaves `snapshotPlanes`, `intersections`, `validBonePoses`, and `figIntersectionBrowser` in the workspace. Static selections apply per snapshot. In `perDataRow`, decisions are synchronized by CSV row across source tabs, so one decision represents the same time frame wherever that row exists. The browser stays open after export.

### Browser layout

The window has three columns: the results table on the left, the ultrasound image with the 2D intersection in the middle, and the 3D scene on the right. The middle image is drawn in millimetres of the image plane (width and depth, origin at the first pixel centre, as `plane.W` and `plane.H` define them), so the gap between the line and the echo can be read off the axes. It shades the [bone-pose uncertainty band](#bone-pose-uncertainty-band) in light blue under the intersection line, which stays drawn on top. The left column is stacked from top to bottom:

1. One tab per source folder, each with a sortable table. The table takes all free height, so long kinematic tables stay easy to scroll.
2. A **Row details** box with a fixed height, in a fixed-width font so the labels line up. Long text scrolls inside the box. For the selected row it shows:

   ```text
   Row 1 · femur_lateral · sequence 1 · packet 1
   QTM quality   Flagged (1 reason)
                 • C_F_PRO_4 marker residual 1.32 mm > 1.00 mm
   Marker fit    RMS 0.18 mm · angle vs QTM 0.38°
                 gaps m1 0.12 · m2 0.20 · m3 0.15 · m4 0.17 mm
   Pose band     95 % · median width 2.36 mm
   Bone pose     average of 44 rows · flagged in 44 of 44
                 • C_F_PRO_4 marker residual > 1.00 mm in 44 of 44 rows (max 1.33 mm)
   ```

   The first line names the acquisition, so it still makes sense after sorting. **QTM quality** lists every reason of this row in full. **Marker fit** is this row's `markerCTFit`, including the gap of each marker. **Pose band** is the median full width of this image's uncertainty band, or why there is none. **Bone pose** is the pose that placed the mesh; an averaged pose also lists its summarised reasons, a per-row pose (`this row`) does not repeat them.
3. The review buttons (**Select all**, **Clear all**, **Export selected**) and the selection counter.

| Column | Shows |
| --- | --- |
| Valid | Review decision (review mode only). Flagged rows can still be approved and exported. |
| Index | Group-local `sourceIndex` of the row. |
| Bone | `F` or `T`. |
| t | MHA packet timestamp (0 for snapshots; useful for kinematic data). |
| Status | Intersection status, or the first reason the row cannot be drawn. Takes the remaining width. |
| Marker RMS (mm) | `intersection.markerCTFit.rmsMm` of this row, two decimals. Two-line header. |
| Angle diff (°) | `intersection.markerCTFit.rotationDifferenceDeg` of this row, two decimals. Two-line header. |
| Quality | `Passed`, `Flagged` or `Not checked` from `intersection.quality`. Only this cell turns amber when flagged; the reasons are in **Row details**. |

The two number columns are text with two decimals, because a uitable ignores number formats for table data. The text is padded, so sorting still follows the numbers (up to 999.99).

All columns are centred. A uitable header always takes its column's alignment, so centring the columns is the only way to centre the headers horizontally. Headers cannot be centred vertically: one-line headers stay at the top when others use two lines.

The project `functions` tree and this tool's `helpers` directory are added to the MATLAB path automatically.

## Output MAT-file structure

**Export Selected** writes a MATLAB v7.3 file once at least one record is approved. The save dialog opens in `output.ultrasoundIntersectionOutputPath`. The file contains two variables:

| Variable | What it holds |
| --- | --- |
| `validSnapshots` | The approved ultrasound records, grouped by source folder. Each record has its image plane (`plane`) and its bone intersection (`intersection`). See [section 1](#1-validsnapshots). |
| `validBonePoses` | The CT bone meshes and their poses in the `ref` frame. See [section 2](#2-validboneposes). |

Load them with:

```matlab
loadedOutput   = load('validSnapshots_yyyyMMdd_HHmmss.mat', 'validSnapshots', 'validBonePoses');
validSnapshots = loadedOutput.validSnapshots;
validBonePoses = loadedOutput.validBonePoses;
```

### Conventions used in all tables

- **Frames.** All 3D points and directions are in the tracker reference frame `ref`. Lengths use the tracker/CT unit (normally mm).
- **Transforms.** `T_<source>_<target>` is a 4-by-4 rigid matrix that maps points from `source` to `target`: `p_target = T_source_target * p_source`.
- **Plane coordinates `(u, v)`.** A point on the image plane is `x = p0 + u*ex + v*ey`, with `0 <= u <= W` and `0 <= v <= H`. `p0` is the top-left image corner, `u` runs along the columns (left to right), and `v` runs along the rows (top to bottom, which is depth). `(u, v)` are physical distances, not pixels.
- **Pixels.** With `du = W/nCols` and `dv = H/nRows`, a plane point falls in pixel `col = floor(u/du) + 1`, `row = floor(v/dv) + 1`.
- **Valid vs. empty.** Records carry `isValid` and `status`. An empty result with `isValid = true` is a real result (for example, the plane does not cross the bone). `isValid = false` means the record was skipped, and `status` says why.

### 1. `validSnapshots`

```text
validSnapshots(1..G)          one element per source folder (browser tab)
+-- name, bone, path
+-- data(1..N_selected)       one element per approved record
    +-- sourceIndex
    +-- plane                 ultrasound image placed in ref        (section 1.3)
    +-- intersection          bone mesh cut by that image plane     (section 1.4)
```

`plane` and `intersection` in the same `data(k)` always describe the same acquisition record.

#### 1.1 Source-folder group: `validSnapshots(g)`

| Field | Type | Meaning |
| --- | --- | --- |
| `name` | char | Source-folder name; also the browser tab title. |
| `bone` | char | `F` (femur) or `T` (tibia), from the folder name. |
| `path` | char | Absolute source-folder path. |
| `data` | 1 x N struct | Approved records in acquisition order. Empty if none were approved; the group itself is always kept. |

#### 1.2 Approved record: `validSnapshots(g).data(k)`

| Field | Type | Meaning |
| --- | --- | --- |
| `sourceIndex` | scalar | Position of this record in the processed group before browser selection. |
| `plane` | struct | The image plane, see section 1.3. |
| `intersection` | struct | The bone intersection, see section 1.4. |

In `perDataRow` mode, approval is per time row: approving a row exports it from every source folder that has that row.

#### 1.3 Image plane: `validSnapshots(g).data(k).plane`

The ultrasound image placed in 3D, using the fCal `ImageToProbe` calibration and the tracked probe and reference poses.

| Field | Type / size | Meaning |
| --- | --- | --- |
| `image` | `nCols x nRows` uint8 | Ultrasound pixels as stored by the MHA reader (width x height). **Transpose it** (`image.'`) to get the `nRows x nCols` layout used by `intersection.mask`. |
| `nRows`, `nCols` | scalar | Image height and width in pixels. |
| `W`, `H` | scalar | Physical image width and height: `nCols - 1` and `nRows - 1` pixel spacings, measured between pixel centers. |
| `T_image_ref` | 4 x 4 | Image-to-`ref` transform. Its columns give `ex`, `ey`, `n`, and `p0`. |
| `p0` | 3 x 1 | Top-left image corner in `ref`. |
| `ex` | 3 x 1 | Unit direction of increasing column (`u`) in `ref`. |
| `ey` | 3 x 1 | Unit direction of increasing row (`v`), pointing deeper, away from the probe, in `ref`. |
| `n` | 3 x 1 | Plane normal in `ref`. |
| `timestamp` | scalar | MHA packet timestamp. |
| `rigidBodyTimestamp` | scalar | Timestamp of the paired Qualisys CSV row. |
| `bone` | char | `F` or `T`, from the owning folder. |
| `snapshotName` | char | Owning source-folder name. |
| `sourceIndex` | scalar | Raw packet index, counted across all MHA/CSV pairs in the folder. |
| `snapshotIndex` | scalar | Source-folder index. |
| `sequenceIndex` | scalar | MHA/CSV pair index inside the folder. |
| `packetIndex`, `rigidBodyRowIndex` | scalar | Coupled MHA packet index and CSV row index (always equal). |
| `isValid`, `status` | logical, char | Whether the plane geometry can be used, and why not. In kinematic mode, invalid geometry is `NaN`. |
| `quality` | struct | QTM quality label of `B_N_REF` and `B_N_PRB` in this CSV row. See [QTM quality labels](#qtm-quality-labels). |

#### 1.4 Bone intersection: `validSnapshots(g).data(k).intersection`

How it is computed: the matching CT bone mesh is moved into `ref` with `T_CT_ref`, and every mesh triangle is cut by the image plane. Each triangle that crosses the plane inside the image gives one short straight line, a **segment**. Together, the segments form the bone outline in the image. A segment is **probe-facing** when its triangle's outward normal points back toward the probe (`-ey`) within 25 degrees. Ultrasound mostly shows these surfaces, so they form the expected bright bone echo.

In the table, `S` is the number of raw segments.

| Field | Type / size | Meaning |
| --- | --- | --- |
| `mask` | `nRows x nCols` logical | `true` where any raw segment passes through the pixel. Overlay it on `plane.image.'`. |
| `pixelList` | K x 2 | The `true` pixels of `mask` as `[row, col]` (from `find(mask)`). Ordered by column, **not** along the contour. |
| `segments3D` | 1 x S cell, each 2 x 3 | The two 3D endpoints `[x y z]` of each segment, in `ref`. **Not clipped** to the image border, so a segment at the edge can reach slightly outside the image. |
| `segmentsUV` | 1 x S cell, each 2 x 2 | The same segments as `[u v]` plane coordinates, **clipped** to the image rectangle. Physical units; convert to pixels with `col = u/du + 1`, `row = v/dv + 1`. |
| `segmentFaceIdx` | S x 1 | For each segment, the triangle (row of `meshCT.ConnectivityList`) that produced it. |
| `segmentFacingScore` | S x 1 | `dot(unit outward face normal, -plane.ey)`, the cosine of the angle to the probe direction. `+1` = faces the probe, `0` = parallel to the beam, `-1` = faces away. `NaN` for zero-area triangles. |
| `probeFacingSegmentMask` | S x 1 logical | `segmentFacingScore >= cosd(25)` (about `0.906`). Selects the three subsets below. |
| `probeFacingSegments3D` | cell, each 2 x 3 | `segments3D(probeFacingSegmentMask)`. |
| `probeFacingSegmentsUV` | cell, each 2 x 2 | `segmentsUV(probeFacingSegmentMask)`. |
| `probeFacingPixels` | M x 2 | `[row, col]` pixels drawn from the probe-facing segments only. There is no mask version of this field. |
| `timestamp` | scalar | Copy of `plane.timestamp`. |
| `isValid`, `status` | logical, char | `true` and `'Computed'` when the geometry was calculated. Otherwise `'Skipped: <reason>'`, for example an invalid plane or a missing bone pin in that CSV row. |
| `quality` | struct | QTM quality label of `B_N_REF`, `B_N_PRB` and this folder's bone pin in this CSV row. Set also for skipped records. See [QTM quality labels](#qtm-quality-labels). |
| `markerCTFit` | struct | Marker fit of this folder's bone pin in this same CSV row (`rmsMm`, `markerResidualsMm`, `rotationDifferenceDeg`), also in static modes where the mesh comes from one averaged pose. `NaN` for folders without a known bone. See [Marker fit to the CT model](#marker-fit-to-the-ct-model). |
| `uncertainty` | struct | Depth band around the probe-facing line from the bone-pose uncertainty: `columns`, `depthRow`, `upperRow`, `lowerRow` (image rows, 1 x K), `halfWidthMm` (1 x K), `medianWidthMm` (median full width), `confidence`, `isValid`, `status`. Same name as the pose record's field, but here it holds the effect in this image, not the 6D covariance. See [Bone-pose uncertainty band](#bone-pose-uncertainty-band). |

Notes:

- The segments are in mesh-face order, not contour order. Draw each segment separately, or order them first; joining them into one polyline gives zigzags.
- The outward normal direction is estimated from the mesh centroid. If the probe-facing subset looks empty or flipped for a bone, check this first.

Example overlay (green = probe-facing, red = other raw segments):

```matlab
s  = validSnapshots(1).data(1);
p  = s.plane;  in = s.intersection;
du = p.W / p.nCols;  dv = p.H / p.nRows;

figure; imshow(p.image.', []); hold on
for k = 1:numel(in.segmentsUV)
    uv = in.segmentsUV{k};
    c  = 'r'; if in.probeFacingSegmentMask(k), c = 'g'; end
    plot(uv(:,1)/du + 1, uv(:,2)/dv + 1, c, 'LineWidth', 1.5);
end
```

### 2. `validBonePoses`

```text
validBonePoses
+-- processingMode, poseHandlingMode, ctPostProcessedMatFile
+-- bonePoses(1..B)           one element per bone (femur, tibia)
    +-- bone, meshCT, T_bone_CT
    +-- data(1..P)            pose records                       (section 2.3)
    +-- baselineData          perDataRow export only
```

#### 2.1 Top level: `validBonePoses`

| Field | Type | Meaning |
| --- | --- | --- |
| `processingMode` | char | `static` or `kinematic`, derived from `poseHandlingMode`. |
| `poseHandlingMode` | char | The configured `bonePoseMode`: `average`, `first`, `last`, or `perDataRow`. |
| `ctPostProcessedMatFile` | char | Absolute path of the source CT MAT file. |
| `bonePoses` | 1 x B struct | One record per processed bone, see section 2.2. |

#### 2.2 Bone: `validBonePoses.bonePoses(b)`

| Field | Type | Meaning |
| --- | --- | --- |
| `bone` | char | `F` or `T`. Matches `validSnapshots(g).bone`. |
| `meshCT` | `triangulation` | Bone surface mesh in CT coordinates. Stored once per bone. |
| `T_bone_CT` | 4 x 4 | Anatomical-bone-frame to CT transform. |
| `data` | 1 x P struct | Pose records, see section 2.3. Static modes: exactly one record. `perDataRow`: one record per approved time row in the approved source groups. |
| `baselineData` | struct | `perDataRow` export only. Pose of CSV row 1, kept as visualization context; it is **not** an approved record. |

#### 2.3 Pose record: `validBonePoses.bonePoses(b).data(p)`

| Field | Type | Meaning |
| --- | --- | --- |
| `T_CT_ref` | 4 x 4 | CT-to-`ref` transform. Apply it to `meshCT.Points` to place the mesh in the same frame as the image planes. |
| `T_bone_ref` | 4 x 4 | Anatomical-bone-frame to `ref` transform. Do **not** apply it to mesh points. |
| `T_pin_ref` | 4 x 4 | Bone-pin to `ref` transform, from the fit of the CT marker centres onto the measured markers. |
| `sourceIndex` | scalar | Raw row index in its source group. An averaged pose keeps the value of its template row. |
| `snapshotIndex`, `sequenceIndex` | scalar | Source-folder and MHA/CSV pair indices. |
| `packetIndex`, `rigidBodyRowIndex` | scalar | Coupled MHA packet and CSV row indices. |
| `rigidBodyTimestamp` | scalar | CSV timestamp, used by the `first` and `last` modes. |
| `sourceSampleCount` | scalar | Number of valid rows averaged (`average`), or `1` for a single row. |
| `isValid`, `status` | logical, char | Whether the pose is usable, and why not. |
| `quality` | struct | QTM quality label of `B_N_REF` and this bone's pin, over every CSV row the pose is built from (all averaged rows for `average`). See [QTM quality labels](#qtm-quality-labels). |
| `markerCTFit` | struct | How well the measured pin markers match the CT model: `rmsMm`, `markerResidualsMm` (4 x 1) and `rotationDifferenceDeg`. Worst value over the averaged rows for `average`. Description only. See [Marker fit to the CT model](#marker-fit-to-the-ct-model). |
| `uncertainty` | struct | How far this pose could plausibly be off, as 6D wiggles `[v; w]` about `pivotPointRef`: `covariance` (6 x 6, mm and rad), `fitCovariance`, `spreadCovariance` (zero for a one-row pose), `sigmaMm` (pooled marker noise), `rowCount`, `pivotPointRef` (3 x 1, ref). See [Bone-pose uncertainty band](#bone-pose-uncertainty-band). |

To find the pose for a snapshot record: in static modes, take the single `data` record of the bone with the same `bone` code. In `perDataRow`, match `snapshotIndex`, `sequenceIndex`, and `rigidBodyRowIndex` with the plane's values.

## Common input problems

- Unequal MHA and CSV file counts, or independently sorted names that do not describe the same order.
- A static pair has anything other than one packet and one CSV row.
- A kinematic folder has multiple pairs, or its packet and CSV row counts differ.
- A CSV is missing `B_N_REF`, `B_N_PRB` or a rigid body implied by `pinSelection`.
- A CSV has no raw marker columns for a selected pin (recorded before November 2026).
- A pin marker was not tracked in a row, so its pose is invalid (all four markers are required).
- The local config has no `qualityRule` section, or a limit is missing, zero or negative. Copy the section from the template.
- The local config has no `uncertaintyBand` section, or its `confidence` is not strictly between 0 and 1 (write `0.95`, not `95`). Copy the section from the template.
- A source-folder name lacks `femur` or `tibia`.
- `bonePoseMode` does not match the acquisition layout.
- A configured input or output directory does not exist, or a configured filename has the wrong extension.
- A selected pin does not match CT `bonepins` or Qualisys names.
- A static dataset has no valid reference/pin pose for a bone.
- The fCal XML does not contain exactly one `ImageToProbe` transform.
- The CT MAT file does not contain both `bones` and `bonepins`.
