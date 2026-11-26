function tests = testSummarizeBrowserRowQuality
%TESTSUMMARIZEBROWSERROWQUALITY Test the browser's quality and marker-fit texts.
% Both intersection browsers show what summarizeBrowserRowQuality writes: the
% Quality, Marker RMS and Angle diff cells, and the lines of the Row details
% box. A wrong verdict or a lost reason would hide a flagged row from the
% user, so these tests use made-up records with known values. No data files
% are needed.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the shared display functions on the path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
projectRoot = fileparts(fileparts(fileparts(fileparts(testFilePath))));
addpath(fullfile(projectRoot, 'functions', 'display'));
end


function testPassedRow(testCase)
%TESTPASSEDROW A clean row says Passed, is not coloured, and its details list
% the source, the marker fit with every marker gap, and the bone pose.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(true, strings(1, 0), 1, 0), 0.1834, 0.3801);
pose = struct('quality', makeQuality(true, strings(1, 0), 32, 0));

[rowSummary, detailLines] = summarizeBrowserRowQuality(3, makePlane(), intersection, pose, "average");

testCase.verifyEqual(rowSummary.qualityText, "Passed");
testCase.verifyFalse(rowSummary.isFlagged);
testCase.verifyEqual(detailLines, [ ...
    "Row 3 · femur_lateral · sequence 2 · packet 1"; ...
    label("QTM quality") + "Passed"; ...
    label("Marker fit") + "RMS 0.18 mm · angle vs QTM 0.38" + char(176); ...
    label("") + "gaps m1 0.12 · m2 0.20 · m3 0.15 · m4 0.17 mm"; ...
    label("Pose band") + "95 % · median width 2.38 mm"; ...
    label("Bone pose") + "average of 32 rows · passed"]);
end


function testFlaggedRowWithTwoReasons(testCase)
%TESTFLAGGEDROWWITHTWOREASONS Every reason is listed in full under its label.
% The averaged bone pose says how many of its rows were flagged and why.
% testCase supplies verification methods. This function has no output.

reasons = ["C_F_PRO_4 marker residual 1.21 mm > 1.00 mm", ...
           "B_N_REF body residual 0.84 mm > 0.80 mm"];
poseReason = "C_F_PRO_4 marker residual > 1.00 mm in 44 of 44 rows (max 1.33 mm)";
intersection = makeIntersection(makeQuality(false, reasons, 1, 1), 0.18, 0.38);
pose = struct('quality', makeQuality(false, poseReason, 44, 44));

[rowSummary, detailLines] = summarizeBrowserRowQuality(1, makePlane(), intersection, pose, "average");

testCase.verifyEqual(rowSummary.qualityText, "Flagged");
testCase.verifyTrue(rowSummary.isFlagged);
testCase.verifyEqual(detailLines([2:4, 8:9]), [ ...
    label("QTM quality") + "Flagged (2 reasons)"; ...
    label("") + "• " + reasons(1); ...
    label("") + "• " + reasons(2); ...
    label("Bone pose") + "average of 44 rows · flagged in 44 of 44"; ...
    label("") + "• " + poseReason]);
end


function testNumbersHaveTwoDecimalsAndSortAsText(testCase)
%TESTNUMBERSHAVETWODECIMALSANDSORTASTEXT Numbers are padded text with two decimals.
% The padding makes text order equal number order, so sorting the column works.
% A missing fit is empty in the table and "not available" in the details.
% testCase supplies verification methods. This function has no output.

values = [12.3456, 0.1834, 4.93];
texts = strings(1, numel(values));
for valueIndex = 1:numel(values)
    rowSummary = summarizeBrowserRowQuality(1, makePlane(), ...
        makeIntersection(makeQuality(true, strings(1, 0), 1, 0), values(valueIndex), NaN), [], "first");
    texts(valueIndex) = rowSummary.markerRmsText;
end
testCase.verifyEqual(texts, [" 12.35", "  0.18", "  4.93"]);
[~, textOrder] = sort(texts);
[~, numberOrder] = sort(values);
testCase.verifyEqual(textOrder, numberOrder);
testCase.verifyEqual(rowSummary.angleDiffText, "");

[~, detailLines] = summarizeBrowserRowQuality(1, makePlane(), ...
    makeIntersection(makeQuality(true, strings(1, 0), 1, 0), NaN, NaN), [], "first");
testCase.verifyTrue(any(detailLines == label("Marker fit") + "not available"));
end


function testRowWithoutBand(testCase)
%TESTROWWITHOUTBAND A row without a band says so and gives the band's reason.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(true, strings(1, 0), 1, 0), 0.2, 0.4);
intersection.uncertainty.isValid = false;
intersection.uncertainty.status = "Invalid: no probe-facing intersection for the nominal pose.";

[~, detailLines] = summarizeBrowserRowQuality(1, makePlane(), intersection, [], "average");

testCase.verifyEqual(detailLines(end), label("Pose band") + ...
    "not available · Invalid: no probe-facing intersection for the nominal pose.");
end


function testPerDataRowPoseAndNoPose(testCase)
%TESTPERDATAROWPOSEANDNOPOSE A per-row pose says "this row" without repeating
% its reasons; without a pose the bone-pose line is left out.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(true, strings(1, 0), 1, 0), 0.2, 0.4);
rowPose = struct('quality', makeQuality(false, "C_F_PRO_4 marker residual 1.10 mm > 1.00 mm", 1, 1));

[~, detailLines] = summarizeBrowserRowQuality(7, makePlane(), intersection, rowPose, "perDataRow");
testCase.verifyEqual(detailLines(end), label("Bone pose") + "this row · flagged");

[~, detailLines] = summarizeBrowserRowQuality(7, makePlane(), intersection, [], "perDataRow");
testCase.verifyFalse(any(startsWith(detailLines, "Bone pose")));
end


function testUncheckedRow(testCase)
%TESTUNCHECKEDROW A label without any CSV row says "Not checked", not "Passed".
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(false, strings(1, 0), 0, 0), NaN, NaN);

rowSummary = summarizeBrowserRowQuality(1, makePlane(), intersection, [], "average");

testCase.verifyEqual(rowSummary.qualityText, "Not checked");
testCase.verifyFalse(rowSummary.isFlagged);
end


%% Helpers

function text = label(name)
%LABEL Pad a label to the 14-character column the details box uses.
% Input: name (text). Output: text (string).
text = string(sprintf('%-14s', name));
end


function plane = makePlane()
%MAKEPLANE Build the plane fields the details header reads.
% Output: plane (scalar struct).
plane = struct('snapshotName', 'femur_lateral', 'sequenceIndex', 2, 'packetIndex', 1);
end


function quality = makeQuality(passed, reasons, rowsChecked, rowsFlagged)
%MAKEQUALITY Build a quality label with the fields combineRowQuality returns.
% Inputs: passed (logical), reasons (string array), rowsChecked and
% rowsFlagged (counts). Output: quality (scalar struct).
quality = struct('passed', passed, 'reasons', reasons, ...
    'rowsChecked', rowsChecked, 'rowsFlagged', rowsFlagged);
end


function intersection = makeIntersection(quality, rmsMm, rotationDifferenceDeg)
%MAKEINTERSECTION Build an intersection record with quality, marker fit and band.
% Inputs: quality (label struct), rmsMm and rotationDifferenceDeg (scalars).
% Output: intersection (scalar struct with the fields the helper reads). The
% band is valid, 95 % and 2.38 mm wide; tests change it where needed.
intersection = struct('quality', quality, 'markerCTFit', struct( ...
    'rmsMm', rmsMm, 'markerResidualsMm', [0.12; 0.20; 0.15; 0.17], ...
    'rotationDifferenceDeg', rotationDifferenceDeg), ...
    'uncertainty', struct('isValid', true, 'status', "Valid", ...
    'confidence', 0.95, 'medianWidthMm', 2.38));
end
