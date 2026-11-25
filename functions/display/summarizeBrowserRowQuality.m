function [rowSummary, detailLines] = summarizeBrowserRowQuality(resultIndex, intersection, bonePoseData, poseHandlingMode)
%SUMMARIZEBROWSERROWQUALITY Turn one record's quality data into browser text.
% The two intersection browsers show the same quality information: four table
% columns (marker RMS, angle difference, quality, quality reason) and a "Row
% details" box with the full reason list. This function builds both from one
% intersection record and its bone pose, so the two browsers always word and
% format them the same way. It only formats text; it never changes the data.
%
% Inputs:
%   resultIndex      - Group-local index of the row, shown in the details box.
%   intersection     - Scalar intersection record with fields:
%                        quality     - QTM quality label of this row (passed,
%                                      reasons, rowsChecked, rowsFlagged);
%                        markerCTFit - marker fit of this row's pin (rmsMm,
%                                      markerResidualsMm, rotationDifferenceDeg).
%   bonePoseData     - Scalar bone-pose record used to draw this row's mesh,
%                      with a quality field. Use [] when no pose is available;
%                      the bone-pose line is then left out.
%   poseHandlingMode - Text such as "average", "first", "last" or "perDataRow",
%                      shown in the bone-pose line.
%
% Outputs:
%   rowSummary  - Scalar struct with the table values of this row:
%                   qualityText   - "Passed", "Flagged" or "Not checked";
%                   isFlagged     - true when the row's QTM data was flagged;
%                   qualityReason - short first reason, plus "(+N more)";
%                   markerRmsText - fit RMS with two decimals, "" when NaN;
%                   angleDiffText - rotation vs QTM with two decimals, "" when NaN.
%   detailLines - Column string array, one line per text line of the box.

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

% The reason column is narrow, so it shows only the first reason in a short
% form ("C_F_PRO_4 1.21 mm > 1.00 mm") and how many more there are. The full
% texts are always in the Row details box below the table.
qualityReason = "";
if ~isempty(quality.reasons)
    qualityReason = regexprep(quality.reasons(1), ' (marker|body) residual ', ' ');
    if numel(quality.reasons) > 1
        qualityReason = qualityReason + sprintf(' (+%d more)', numel(quality.reasons) - 1);
    end
end

% uitable ignores number formats for table data and would show 0.1800, so
% the two numbers are written as text with two decimals. The width of 6 pads
% small values with leading spaces, which keeps text sorting in numeric order
% up to 999.99. A missing fit stays empty instead of showing NaN.
markerRmsText = formatTwoDecimals(intersection.markerCTFit.rmsMm);
angleDiffText = formatTwoDecimals(intersection.markerCTFit.rotationDifferenceDeg);

rowSummary = struct( ...
    'qualityText', qualityText, ...
    'isFlagged', qualityText == "Flagged", ...
    'qualityReason', qualityReason, ...
    'markerRmsText', markerRmsText, ...
    'angleDiffText', angleDiffText);

%% ROW DETAILS TEXT
% First the row's own verdict, then every reason on its own line, so a row
% with several problems can be read completely without widening the table.
detailLines = sprintf("Row %d · QTM quality: %s", resultIndex, lower(qualityText));
for reasonIndex = 1:numel(quality.reasons)
    detailLines(end + 1, 1) = "   · " + quality.reasons(reasonIndex); %#ok<AGROW>
end

% Then the bone pose that placed the mesh. A static pose stands for many CSV
% rows, so its line says how many of them were flagged; a per-row pose stands
% for one row and only needs its verdict. In perDataRow mode the pose belongs
% to this row, which the line says in plain words.
if ~isempty(bonePoseData)
    poseLabel = string(poseHandlingMode);
    if poseLabel == "perDataRow"
        poseLabel = "this row";
    end
    poseQuality = bonePoseData.quality;
    if poseQuality.rowsChecked > 1 && poseQuality.rowsFlagged > 0
        poseVerdict = sprintf("flagged in %d of %d rows", poseQuality.rowsFlagged, poseQuality.rowsChecked);
    elseif poseQuality.rowsChecked > 1
        poseVerdict = sprintf("passed in all %d rows", poseQuality.rowsChecked);
    elseif poseQuality.rowsChecked == 1 && poseQuality.passed
        poseVerdict = "passed";
    elseif poseQuality.rowsChecked == 1
        poseVerdict = "flagged";
    else
        poseVerdict = "not checked";
    end
    detailLines(end + 1, 1) = sprintf("Bone pose (%s): %s", poseLabel, poseVerdict);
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
