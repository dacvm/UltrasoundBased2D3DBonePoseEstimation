function tests = testSummarizeBrowserRowQuality
%TESTSUMMARIZEBROWSERROWQUALITY Test the browser's quality and marker-fit texts.
% Both intersection browsers show what summarizeBrowserRowQuality writes: the
% Quality, Quality reason, Marker RMS and Angle diff cells, and the lines of
% the Row details box. A wrong verdict or a lost reason would hide a flagged
% row from the user, so these tests use made-up records with known values.
% No data files are needed.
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
%TESTPASSEDROW A clean row says Passed, has no reason and is not coloured.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(true, strings(1, 0), 1, 0), 0.1834, 0.3801);
pose = struct('quality', makeQuality(true, strings(1, 0), 32, 0));

[rowSummary, detailLines] = summarizeBrowserRowQuality(3, intersection, pose, "average");

testCase.verifyEqual(rowSummary.qualityText, "Passed");
testCase.verifyFalse(rowSummary.isFlagged);
testCase.verifyEqual(rowSummary.qualityReason, "");
testCase.verifyEqual(detailLines, [ ...
    "Row 3 · QTM quality: passed"; ...
    "Bone pose (average): passed in all 32 rows"]);
end


function testFlaggedRowWithTwoReasons(testCase)
%TESTFLAGGEDROWWITHTWOREASONS The table shows a short first reason and a count.
% The details box lists every reason in full, and the averaged bone pose says
% how many of its rows were flagged.
% testCase supplies verification methods. This function has no output.

reasons = ["C_F_PRO_4 marker residual 1.21 mm > 1.00 mm", ...
           "B_N_REF body residual 0.84 mm > 0.80 mm"];
intersection = makeIntersection(makeQuality(false, reasons, 1, 1), 0.18, 0.38);
pose = struct('quality', makeQuality(false, "C_F_PRO_4 ... in 44 of 44 rows", 44, 44));

[rowSummary, detailLines] = summarizeBrowserRowQuality(1, intersection, pose, "average");

testCase.verifyEqual(rowSummary.qualityText, "Flagged");
testCase.verifyTrue(rowSummary.isFlagged);
testCase.verifyEqual(rowSummary.qualityReason, "C_F_PRO_4 1.21 mm > 1.00 mm (+1 more)");
testCase.verifyEqual(detailLines, [ ...
    "Row 1 · QTM quality: flagged"; ...
    "   · " + reasons(1); ...
    "   · " + reasons(2); ...
    "Bone pose (average): flagged in 44 of 44 rows"]);
end


function testNotTrackedReasonKeepsItsText(testCase)
%TESTNOTTRACKEDREASONKEEPSITSTEXT A missing-marker reason is shown unchanged.
% Only residual texts are shortened; "not tracked" has nothing to shorten.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(false, "C_T_DIS_2 marker not tracked", 1, 1), NaN, NaN);

rowSummary = summarizeBrowserRowQuality(1, intersection, [], "average");

testCase.verifyEqual(rowSummary.qualityReason, "C_T_DIS_2 marker not tracked");
end


function testNumbersHaveTwoDecimalsAndSortAsText(testCase)
%TESTNUMBERSHAVETWODECIMALSANDSORTASTEXT Numbers are padded text with two decimals.
% The padding makes text order equal number order, so sorting the column works.
% A missing fit is empty instead of NaN.
% testCase supplies verification methods. This function has no output.

values = [12.3456, 0.1834, 4.93];
texts = strings(1, numel(values));
for valueIndex = 1:numel(values)
    rowSummary = summarizeBrowserRowQuality(1, ...
        makeIntersection(makeQuality(true, strings(1, 0), 1, 0), values(valueIndex), NaN), [], "first");
    texts(valueIndex) = rowSummary.markerRmsText;
end

testCase.verifyEqual(texts, [" 12.35", "  0.18", "  4.93"]);
[~, textOrder] = sort(texts);
[~, numberOrder] = sort(values);
testCase.verifyEqual(textOrder, numberOrder);
testCase.verifyEqual(rowSummary.angleDiffText, "");
end


function testPerDataRowPoseAndNoPose(testCase)
%TESTPERDATAROWPOSEANDNOPOSE A per-row pose says "this row"; no pose, no line.
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(true, strings(1, 0), 1, 0), 0.2, 0.4);
rowPose = struct('quality', makeQuality(false, "C_F_PRO_4 marker residual 1.10 mm > 1.00 mm", 1, 1));

[~, detailLines] = summarizeBrowserRowQuality(7, intersection, rowPose, "perDataRow");
testCase.verifyEqual(detailLines(end), "Bone pose (this row): flagged");

[~, detailLines] = summarizeBrowserRowQuality(7, intersection, [], "perDataRow");
testCase.verifyEqual(detailLines, "Row 7 · QTM quality: passed");
end


function testUncheckedRow(testCase)
%TESTUNCHECKEDROW A label without any CSV row says "Not checked", not "Passed".
% testCase supplies verification methods. This function has no output.

intersection = makeIntersection(makeQuality(false, strings(1, 0), 0, 0), NaN, NaN);

rowSummary = summarizeBrowserRowQuality(1, intersection, [], "average");

testCase.verifyEqual(rowSummary.qualityText, "Not checked");
testCase.verifyFalse(rowSummary.isFlagged);
end


%% Helpers

function quality = makeQuality(passed, reasons, rowsChecked, rowsFlagged)
%MAKEQUALITY Build a quality label with the fields combineRowQuality returns.
% Inputs: passed (logical), reasons (string array), rowsChecked and
% rowsFlagged (counts). Output: quality (scalar struct).
quality = struct('passed', passed, 'reasons', reasons, ...
    'rowsChecked', rowsChecked, 'rowsFlagged', rowsFlagged);
end


function intersection = makeIntersection(quality, rmsMm, rotationDifferenceDeg)
%MAKEINTERSECTION Build an intersection record with quality and marker fit.
% Inputs: quality (label struct), rmsMm and rotationDifferenceDeg (scalars).
% Output: intersection (scalar struct with the fields the helper reads).
intersection = struct('quality', quality, 'markerCTFit', struct( ...
    'rmsMm', rmsMm, 'markerResidualsMm', nan(4, 1), ...
    'rotationDifferenceDeg', rotationDifferenceDeg));
end
