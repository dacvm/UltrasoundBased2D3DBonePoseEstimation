function tests = testCheckRigidBodyQuality
%TESTCHECKRIGIDBODYQUALITY Test the QTM residual check and the label it feeds.
% The quality rule labels CSV rows whose QTM marker or body residuals exceed
% fixed limits. A wrong comparison or a label built from the wrong bodies
% would silently mark good data as bad (or the reverse), so these tests use
% made-up body records with known residuals. No data files are needed.
% They cover checkRigidBodyQuality (one row) and combineRowQuality (the
% label of one result, built from one or many rows).
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the pipeline helpers on the path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
toolRoot = fileparts(fileparts(testFilePath));
addpath(fullfile(toolRoot, 'helpers'));
end


%% checkRigidBodyQuality

function testCleanRowPasses(testCase)
%TESTCLEANROWPASSES Residuals below both limits give no reasons.
% testCase supplies verification methods. This function has no output.

row = makeRow({'B_N_REF', makeBody('B_N_REF', 0.3, [0.2 0.4 0.5 0.6])});

rowQuality = checkRigidBodyQuality(row, {'B_N_REF'}, defaultRule());

testCase.verifyTrue(rowQuality.passed);
testCase.verifyEmpty(rowQuality.reasons);
testCase.verifyEmpty(rowQuality.issues);
end


function testHighMarkerResidualFails(testCase)
%TESTHIGHMARKERRESIDUALFAILS One noisy marker fails with its label and value.
% testCase supplies verification methods. This function has no output.

row = makeRow({'C_F_PRO', makeBody('C_F_PRO', 0.4, [0.3 0.3 0.3 1.21])});

rowQuality = checkRigidBodyQuality(row, {'C_F_PRO'}, defaultRule());

testCase.verifyFalse(rowQuality.passed);
testCase.verifyEqual(rowQuality.reasons, "C_F_PRO_4 marker residual 1.21 mm > 1.00 mm");
testCase.verifyEqual(rowQuality.issues.kind, "markerResidual");
testCase.verifyEqual(rowQuality.issues.source, "C_F_PRO_4");
end


function testHighBodyResidualFails(testCase)
%TESTHIGHBODYRESIDUALFAILS A poor template fit fails on the body rule.
% testCase supplies verification methods. This function has no output.

row = makeRow({'B_N_REF', makeBody('B_N_REF', 0.85, [0.2 0.2 0.2 0.2])});

rowQuality = checkRigidBodyQuality(row, {'B_N_REF'}, defaultRule());

testCase.verifyFalse(rowQuality.passed);
testCase.verifyEqual(rowQuality.reasons, "B_N_REF body residual 0.85 mm > 0.80 mm");
end


function testValueAtLimitPasses(testCase)
%TESTVALUEATLIMITPASSES Exactly at the limit is allowed; only above fails.
% testCase supplies verification methods. This function has no output.

row = makeRow({'B_N_PRB', makeBody('B_N_PRB', 0.8, [1.0 1.0 1.0 1.0])});

rowQuality = checkRigidBodyQuality(row, {'B_N_PRB'}, defaultRule());

testCase.verifyTrue(rowQuality.passed);
end


function testMissingMarkerFails(testCase)
%TESTMISSINGMARKERFAILS A marker the cameras did not see fails as "not tracked".
% testCase supplies verification methods. This function has no output.

body = makeBody('C_T_DIS', 0.4, [0.3 NaN 0.3 0.3]);
body.markers(2, :) = NaN;
row = makeRow({'C_T_DIS', body});

rowQuality = checkRigidBodyQuality(row, {'C_T_DIS'}, defaultRule());

testCase.verifyFalse(rowQuality.passed);
testCase.verifyEqual(rowQuality.reasons, "C_T_DIS_2 marker not tracked");
testCase.verifyEqual(rowQuality.issues.kind, "missing");
end


function testSeveralProblemsGiveAllReasons(testCase)
%TESTSEVERALPROBLEMSGIVEALLREASONS Every problem of a body is reported.
% testCase supplies verification methods. This function has no output.

row = makeRow({'C_F_PRO', makeBody('C_F_PRO', 0.9, [1.1 0.3 0.3 1.3])});

rowQuality = checkRigidBodyQuality(row, {'C_F_PRO'}, defaultRule());

testCase.verifyEqual(rowQuality.reasons, [ ...
    "C_F_PRO body residual 0.90 mm > 0.80 mm", ...
    "C_F_PRO_1 marker residual 1.10 mm > 1.00 mm", ...
    "C_F_PRO_4 marker residual 1.30 mm > 1.00 mm"]);
end


%% combineRowQuality

function testLabelKeepsOnlyRelevantBodies(testCase)
%TESTLABELKEEPSONLYRELEVANTBODIES A femur problem does not flag a tibia result.
% testCase supplies verification methods. This function has no output.

rowQuality = checkRigidBodyQuality(makeFemurProblemRow(1.21), ...
    {'B_N_REF', 'C_F_PRO', 'C_T_DIS'}, defaultRule());

tibiaQuality = combineRowQuality({rowQuality}, {'B_N_REF', 'C_T_DIS'});
femurQuality = combineRowQuality({rowQuality}, {'B_N_REF', 'C_F_PRO'});

testCase.verifyTrue(tibiaQuality.passed);
testCase.verifyEmpty(tibiaQuality.reasons);
testCase.verifyFalse(femurQuality.passed);
testCase.verifyEqual(femurQuality.reasons, "C_F_PRO_4 marker residual 1.21 mm > 1.00 mm");
testCase.verifyEqual([femurQuality.rowsChecked, femurQuality.rowsFlagged], [1, 1]);
end


function testLabelCountsManyRows(testCase)
%TESTLABELCOUNTSMANYROWS An averaged result lists each problem once with its count.
% Three rows, two with a noisy femur marker 4: the label must say 2 of 3
% rows and report the largest value.
% testCase supplies verification methods. This function has no output.

bodyNames = {'B_N_REF', 'C_F_PRO'};
rowQualities = { ...
    checkRigidBodyQuality(makeFemurProblemRow(1.04), bodyNames, defaultRule()), ...
    checkRigidBodyQuality(makeFemurProblemRow(0.50), bodyNames, defaultRule()), ...
    checkRigidBodyQuality(makeFemurProblemRow(1.32), bodyNames, defaultRule())};

quality = combineRowQuality(rowQualities, bodyNames);

testCase.verifyFalse(quality.passed);
testCase.verifyEqual([quality.rowsChecked, quality.rowsFlagged], [3, 2]);
testCase.verifyEqual(quality.reasons, ...
    "C_F_PRO_4 marker residual > 1.00 mm in 2 of 3 rows (max 1.32 mm)");
end


%% Local helpers

function qualityRule = defaultRule()
%DEFAULTRULE The limits agreed for the project: marker 1.0 mm, body 0.8 mm.
% Output: qualityRule - struct with maxMarkerResidualMm and maxBodyResidualMm.

qualityRule = struct('maxMarkerResidualMm', 1.0, 'maxBodyResidualMm', 0.8);
end


function body = makeBody(bodyName, bodyResidual, markerResiduals)
%MAKEBODY Build a body record shaped like readCSV_qualisysRigidBodiesV02 output.
% Inputs: bodyName, bodyResidual (mm), markerResiduals (1xN, mm).
% Output: body - struct with residual, markerLabels, markers, markerResiduals.
% Marker positions are arbitrary finite values; only residuals matter here.

numberOfMarkers = numel(markerResiduals);
body = struct( ...
    'residual', bodyResidual, ...
    'markerLabels', {arrayfun(@(n) sprintf('%s_%d', bodyName, n), 1:numberOfMarkers, 'UniformOutput', false)}, ...
    'markers', 10 * (1:numberOfMarkers).' * [1 1 1], ...
    'markerResiduals', markerResiduals(:));
end


function row = makeRow(namesAndBodies)
%MAKEROW Build a one-row table with one cell column per body.
% Input: namesAndBodies - 1x(2K) cell alternating body name and body record.
% Output: row - one-row table, like one row of the CSV reader output.

bodyNames = namesAndBodies(1:2:end);
bodies    = namesAndBodies(2:2:end);
row = table('Size', [1, numel(bodyNames)], ...
    'VariableTypes', repmat({'cell'}, 1, numel(bodyNames)), ...
    'VariableNames', bodyNames);
for bodyIndex = 1:numel(bodyNames)
    row.(bodyNames{bodyIndex}) = bodies(bodyIndex);
end
end


function row = makeFemurProblemRow(femurMarker4Residual)
%MAKEFEMURPROBLEMROW A clean ref and tibia with a chosen femur marker-4 residual.
% Input: femurMarker4Residual (mm). Output: row - one-row table.

row = makeRow({ ...
    'B_N_REF', makeBody('B_N_REF', 0.3, [0.2 0.2 0.2 0.2]), ...
    'C_F_PRO', makeBody('C_F_PRO', 0.4, [0.3 0.3 0.3 femurMarker4Residual]), ...
    'C_T_DIS', makeBody('C_T_DIS', 0.3, [0.2 0.2 0.2 0.2])});
end
