function tests = testIntensityBoneLikelihoodCost
%TESTINTENSITYBONELIKELIHOODCOST Test the dev cost and its validator on a synthetic scene.
% The scene is a box-shaped "bone" under one image plane, with a synthetic
% image that shows a bone echo exactly where the top of the box cuts the
% plane. Every answer is known from the construction, so the tests need no
% data files and no ground truth. They follow the test plan in
% ../../notes.md (tests 6 and 7) and check the validator.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the framework and the dev functions on the path.
% The tests live in implementation/tests/, next to implementation/functions/,
% and four folders below the project root.

testsFolder          = fileparts(mfilename('fullpath'));
implementationFolder = fileparts(testsFolder);
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));
end


%% COST

function testCostIsLowestWhenTheLineLiesOnTheEcho(testCase)
%TESTCOSTISLOWESTWHENTHELINELIESONTHEECHO A pose on the echo must beat poses 2 mm off.
% Test 7 of the plan. At pose zero the predicted line is the top of the
% box, at 10 mm depth, on the synthetic echo. Moving the bone 2 mm up or
% down moves the line off the echo, so the cost must rise on both sides,
% while the reach step keeps it below 1 (the line still reads part of the
% echo). The scene's data holds no bone-surface fields at all, so this also
% shows that the cost needs no segmentation (test 6). A reach of 1.5 mm
% keeps the 2 mm steps clearly apart.

settings = defaultBoneLikelihoodSettings();
settings.reachSigmaMm = 1.5;
[data, config] = makeBoxScene(settings);

costOnEcho    = cost_intensityBoneLikelihood(zeros(6, 1), data, config);
costDeeper    = cost_intensityBoneLikelihood([0; 0;  2; 0; 0; 0], data, config);
costShallower = cost_intensityBoneLikelihood([0; 0; -2; 0; 0; 0], data, config);

verifyFalse(testCase, isfield(data, 'boneSurfaceMeasurements'));
verifyLessThan(testCase, costOnEcho, 0.1);
verifyGreaterThan(testCase, costDeeper, costOnEcho + 0.1);
verifyGreaterThan(testCase, costShallower, costOnEcho + 0.1);
verifyLessThan(testCase, max(costDeeper, costShallower), 1);
end


function testCostIsOneMinusMeanPlaneEvidence(testCase)
%TESTCOSTISONEMINUSMEANPLANEEVIDENCE A constant map must be read back exactly.
% With B_hat = 0.3 everywhere, every sample point reads 0.3, so the plane
% evidence is 0.3 and the cost 0.7.

[data, config] = makeBoxScene(defaultBoneLikelihoodSettings());
data.extra.intensityBoneLikelihood.maps{1} = single(0.3 * ones(size(data.imagePlanesRef.image)));

[cost, details] = cost_intensityBoneLikelihood(zeros(6, 1), data, config);

verifyGreaterThan(testCase, details.perPlaneSampleCount, 0);
verifyEqual(testCase, details.perPlaneEvidence, 0.3, 'AbsTol', 1e-6);
verifyEqual(testCase, cost, 0.7, 'AbsTol', 1e-6);
end


function testPoseWithoutVisibleBoneHasCostOne(testCase)
%TESTPOSEWITHOUTVISIBLEBONEHASCOSTONE A plane without visible bone counts as no evidence.
% Moving the bone half a metre away leaves no bone in the image, so there
% are no sample points and the cost must be exactly 1.

[data, config] = makeBoxScene(defaultBoneLikelihoodSettings());

[cost, details] = cost_intensityBoneLikelihood([500; 500; 500; 0; 0; 0], data, config);

verifyEqual(testCase, details.perPlaneSampleCount, 0);
verifyEqual(testCase, cost, 1);
end


%% VALIDATOR

function testValidatorReturnsCanonicalSettings(testCase)
%TESTVALIDATORRETURNSCANONICALSETTINGS Check one accepted configuration.
% Single precision, column lists and a shuffled field order show that the
% validator normalizes them into the documented order as doubles.

fixedParameters = struct('belowWindowMinMm', 3, 'echoPeakPercentile', 99.9, ...
    'boneEchoThicknessMm', single(0.4), 'sampleSpacingMm', 0.1);
hyperparameters = struct('reachSigmaMm', [0; 1.5; 3], 'belowWindowMm', 6, 'belowGapMm', [1 3]);

[fixedParameters, hyperparameters] = validate_cost_intensityBoneLikelihood(fixedParameters, hyperparameters);

verifyEqual(testCase, fieldnames(fixedParameters).', ...
    {'sampleSpacingMm', 'boneEchoThicknessMm', 'echoPeakPercentile', 'belowWindowMinMm'});
verifyEqual(testCase, fieldnames(hyperparameters).', {'belowGapMm', 'belowWindowMm', 'reachSigmaMm'});
verifyClass(testCase, fixedParameters.boneEchoThicknessMm, 'double');
verifyEqual(testCase, hyperparameters.reachSigmaMm, [0 1.5 3]);
end


function testValidatorRejectsInvalidSettings(testCase)
%TESTVALIDATORREJECTSINVALIDSETTINGS Check field names, value ranges and the window rule.
% testCase provides MATLAB verification methods. This function has no output.

validFixed = struct('sampleSpacingMm', 0.1, 'boneEchoThicknessMm', 0.4, ...
    'echoPeakPercentile', 99.9, 'belowWindowMinMm', 3);
validHyper = struct('belowGapMm', 3, 'belowWindowMm', 6, 'reachSigmaMm', [1.5 3]);

% Missing and unknown fields are JSON spelling mistakes.
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(rmfield(validFixed, 'belowWindowMinMm'), validHyper), ...
    'validate_cost_intensityBoneLikelihood:MissingParameter');
unknownHyper = validHyper;
unknownHyper.misspelledParameter = 1;
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(validFixed, unknownHyper), ...
    'validate_cost_intensityBoneLikelihood:UnexpectedParameter');

% Values out of range: a negative reach, a zero window, a percentile at or
% below the median, and a repeated candidate.
negativeReach = validHyper;
negativeReach.reachSigmaMm = -1;
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(validFixed, negativeReach), ...
    'MATLAB:validate_cost_intensityBoneLikelihood:expectedNonnegative');
zeroWindow = validHyper;
zeroWindow.belowWindowMm = 0;
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(validFixed, zeroWindow), ...
    'MATLAB:validate_cost_intensityBoneLikelihood:expectedPositive');
lowPercentile = validFixed;
lowPercentile.echoPeakPercentile = 40;
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(lowPercentile, validHyper), ...
    'MATLAB:validate_cost_intensityBoneLikelihood:notGreater');
duplicateGap = validHyper;
duplicateGap.belowGapMm = [3 3];
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(validFixed, duplicateGap), ...
    'validate_cost_intensityBoneLikelihood:DuplicateCandidate');

% L_min above a candidate L would switch S off for that whole run.
shortWindow = validHyper;
shortWindow.belowWindowMm = [2 6];
verifyError(testCase, @() validate_cost_intensityBoneLikelihood(validFixed, shortWindow), ...
    'validate_cost_intensityBoneLikelihood:WindowShorterThanMinimum');
end


%%

function [data, config] = makeBoxScene(settings)
%MAKEBOXSCENE One image plane above a box-shaped bone, with a matching echo.
% settings are the cost settings (defaultBoneLikelihoodSettings or a
% changed copy). data and config hold only what the cost reads.
%
% The image plane is the x-z plane of ref (y = 0): u runs along +x, depth v
% along +z, so the probe looks down +z. The plane is 20 mm wide and 30 mm
% deep, with pixels of 0.2 mm across and 0.1 mm deep. The box spans
% x -5..25, y -5..5 and z 10..20 mm, so its top face (z = 10, facing the
% probe) cuts the plane in a straight line at 10 mm depth across the whole
% image. The image shows a 1 mm echo at 10-11 mm depth on background 16,
% where that line lies; nothing is below it.

% The plane axes and the transform built from them; n completes a
% right-handed frame.
plane.p0 = [0; 0; 0];
plane.ex = [1; 0; 0];
plane.ey = [0; 0; 1];
plane.n  = cross(plane.ex, plane.ey);
plane.T_image_ref = [plane.ex, plane.ey, plane.n, plane.p0; 0 0 0 1];
plane.W = 20;
plane.H = 30;
plane.nCols = 100;
plane.nRows = 300;
plane.timestamp = 0;

% The echo under the top face: rows 101-110 cover 10.0-11.0 mm.
image = 16 * ones(plane.nCols, plane.nRows);
image(:, 101:110) = 255;
plane.image = image;

% The box: 8 corners and 12 triangles, all ordered so that their normals
% point outward (the facing filter needs one consistent orientation).
[x0, x1, y0, y1, z0, z1] = deal(-5, 25, -5, 5, 10, 20);
boxPoints = [x0 y0 z0; x1 y0 z0; x1 y1 z0; x0 y1 z0; ...
             x0 y0 z1; x1 y0 z1; x1 y1 z1; x0 y1 z1];
boxFaces  = [1 3 2; 1 4 3; ...   % z = 10, facing the probe
             5 6 7; 5 7 8; ...   % z = 20
             1 2 6; 1 6 5; ...   % y = -5
             4 8 7; 4 7 3; ...   % y = 5
             1 5 8; 1 8 4; ...   % x = -5
             2 3 7; 2 7 6];      % x = 25

% The box is already where the echo is, so the start pose is the identity
% and pose zero is the right answer.
data.boneMeshCT       = triangulation(boxFaces, boxPoints);
data.T_bone_CT        = eye(4);
data.T_CT_ref_initial = eye(4);
data.pivotPointRef    = mean(boxPoints, 1).';
data.imagePlanesRef   = plane;

% Only the settings the geometry and the cost read.
config.intersection.normalFacingToleranceDeg = 30;
config.logging.printEvaluationProgress       = false;
config.cost.parameters                       = settings;

% The preparation step: build B_hat for the image.
data = addBoneLikelihoodMapsToData(data, settings);
end
