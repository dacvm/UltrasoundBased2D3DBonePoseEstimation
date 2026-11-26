function [rowSummary, detailLines] = summarizeBrowserRowQuality(resultIndex, plane, intersection, bonePoseData, poseHandlingMode)
%SUMMARIZEBROWSERROWQUALITY Turn one record's quality data into browser text.
% The two intersection browsers show the same quality information: three
% table columns (marker RMS, angle difference, quality) and a "Row details"
% box with the full reasons, the marker fit, the width of the bone-pose
% uncertainty band and the bone-pose verdict. This
% function builds both from one record, so the two browsers always word and
% format them the same way. It only formats text; it never changes the data.
%
% Inputs:
%   resultIndex      - Group-local index of the row, shown in the details box.
%   plane            - Scalar plane record with snapshotName, sequenceIndex
%                      and packetIndex, used to name the row's source.
%   intersection     - Scalar intersection record with fields:
%                        quality     - QTM quality label of this row (passed,
%                                      reasons, rowsChecked, rowsFlagged);
%                        markerCTFit - marker fit of this row's pin (rmsMm,
%                                      markerResidualsMm, rotationDifferenceDeg);
%                        uncertainty - bone-pose uncertainty band (isValid,
%                                      status, confidence, medianWidthMm).
%   bonePoseData     - Scalar bone-pose record used to draw this row's mesh,
%                      with a quality field. Use [] when no pose is available;
%                      the bone-pose lines are then left out.
%   poseHandlingMode - Text such as "average", "first", "last" or "perDataRow".
%
% Outputs:
%   rowSummary  - Scalar struct with the table values of this row:
%                   qualityText   - "Passed", "Flagged" or "Not checked";
%                   isFlagged     - true when the row's QTM data was flagged;
%                   markerRmsText - fit RMS with two decimals, "" when NaN;
%                   angleDiffText - rotation vs QTM with two decimals, "" when NaN.
%   detailLines - Column string array, one line per text line of the box. The
%                 box uses a fixed-width font, so the labels form one column.

%% TABLE VALUES
% The quality label answers one yes/no question, so the table shows it as one
% word. A label that was never checked (no CSV row behind it) says so instead
% of pretending to have passed.
quality = intersection.quality;
if quality.rowsChecked == 0
    qualityText = "Not checked";
elseif quality.passed
    qualityText = "Passed";
else
    qualityText = "Flagged";
end

% uitable ignores number formats for table data and would show 0.1800, so
% the two numbers are written as text with two decimals. The width of 6 pads
% small values with leading spaces, which keeps text sorting in numeric order
% up to 999.99. A missing fit stays empty instead of showing NaN.
markerCTFit = intersection.markerCTFit;
rowSummary = struct( ...
    'qualityText', qualityText, ...
    'isFlagged', qualityText == "Flagged", ...
    'markerRmsText', formatTwoDecimals(markerCTFit.rmsMm), ...
    'angleDiffText', formatTwoDecimals(markerCTFit.rotationDifferenceDeg));

%% ROW DETAILS TEXT
% Every block starts with a label padded to one width, and its extra lines are
% indented to the same column, so the eye can run down the labels on the left.
labelWidth = 14;
indent = string(blanks(labelWidth));
label = @(text) string(sprintf('%-*s', labelWidth, text));

% First say which acquisition this is, so the box still makes sense after the
% table was sorted.
detailLines = sprintf("Row %d · %s · sequence %d · packet %d", resultIndex, ...
    string(plane.snapshotName), plane.sequenceIndex, plane.packetIndex);

% Then the row's own QTM verdict with every reason in full.
qualityLine = label("QTM quality") + qualityText;
if ~isempty(quality.reasons)
    qualityLine = qualityLine + sprintf(" (%d reason%s)", numel(quality.reasons), ...
        pluralS(numel(quality.reasons)));
end
detailLines(end + 1, 1) = qualityLine;
for reasonIndex = 1:numel(quality.reasons)
    detailLines(end + 1, 1) = indent + "• " + quality.reasons(reasonIndex); %#ok<AGROW>
end

% Then how well this row's pin markers matched the CT model, including the
% gap of each marker, so a single displaced marker is easy to spot.
if isnan(markerCTFit.rmsMm)
    detailLines(end + 1, 1) = label("Marker fit") + "not available";
else
    % The angle is NaN when QTM had no pose of its own for this pin.
    angleText = "n/a";
    if ~isnan(markerCTFit.rotationDifferenceDeg)
        angleText = sprintf("%.2f%s", markerCTFit.rotationDifferenceDeg, char(176));
    end
    detailLines(end + 1, 1) = label("Marker fit") + ...
        sprintf("RMS %.2f mm · angle vs QTM %s", markerCTFit.rmsMm, angleText);
    gapTexts = arrayfun(@(markerNumber) sprintf("m%d %.2f", markerNumber, ...
        markerCTFit.markerResidualsMm(markerNumber)), 1:numel(markerCTFit.markerResidualsMm));
    detailLines(end + 1, 1) = indent + "gaps " + strjoin(gapTexts, " · ") + " mm";
end

% Then how thick the bone-pose uncertainty band is in this image, which says
% how far the drawn line could plausibly move here. Without a band, its
% status explains why (for example no probe-facing line in this image).
band = intersection.uncertainty;
if band.isValid
    detailLines(end + 1, 1) = label("Pose band") + sprintf("%g %% · median width %.2f mm", ...
        100 * band.confidence, band.medianWidthMm);
else
    detailLines(end + 1, 1) = label("Pose band") + "not available · " + string(band.status);
end

% Finally the bone pose that placed the mesh. A static pose stands for many
% CSV rows, so it says how many were flagged and why; a per-row pose stands
% for this row only and needs just its verdict.
if ~isempty(bonePoseData)
    poseQuality = bonePoseData.quality;
    poseMode = string(poseHandlingMode);
    if poseMode == "perDataRow"
        poseSource = "this row";
    elseif poseQuality.rowsChecked > 1
        poseSource = sprintf("%s of %d rows", poseMode, poseQuality.rowsChecked);
    else
        poseSource = poseMode;
    end
    if poseQuality.rowsChecked == 0
        poseVerdict = "not checked";
    elseif poseQuality.rowsFlagged == 0
        poseVerdict = "passed";
    elseif poseQuality.rowsChecked > 1
        poseVerdict = sprintf("flagged in %d of %d", poseQuality.rowsFlagged, poseQuality.rowsChecked);
    else
        poseVerdict = "flagged";
    end
    detailLines(end + 1, 1) = label("Bone pose") + poseSource + " · " + poseVerdict;

    % The reasons of a many-row pose are summaries with counts, which the row
    % reasons above do not show. A one-row pose would only repeat them.
    if poseQuality.rowsChecked > 1
        for reasonIndex = 1:numel(poseQuality.reasons)
            detailLines(end + 1, 1) = indent + "• " + poseQuality.reasons(reasonIndex); %#ok<AGROW>
        end
    end
end
end


function valueText = formatTwoDecimals(value)
%FORMATTWODECIMALS Write one number as padded text with two decimals.
% Input: value (scalar double). Output: valueText (string), "" for NaN.
if isnan(value)
    valueText = "";
else
    valueText = string(sprintf('%6.2f', value));
end
end


function suffix = pluralS(count)
%PLURALS Return "s" for counts other than one, so "1 reason" / "2 reasons".
% Input: count (scalar). Output: suffix (char).
suffix = '';
if count ~= 1
    suffix = 's';
end
end
