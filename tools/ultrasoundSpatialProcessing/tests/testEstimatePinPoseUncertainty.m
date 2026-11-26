function tests = testEstimatePinPoseUncertainty
%TESTESTIMATEPINPOSEUNCERTAINTY Test the bone-pose uncertainty from pin markers.
% The uncertainty band in the ultrasound browser is built from this 6x6
% covariance, so the tests check its two terms separately with synthetic
% markers. The key test compares the closed-form fit covariance with many
% real refits of noisy markers, which checks the approximation itself.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the shared functions and the pipeline helpers on the path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
toolRoot = fileparts(fileparts(testFilePath));
projectRoot = fileparts(fileparts(toolRoot));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(toolRoot, 'helpers'));
end


function testSingleRowHasNoSpread(testCase)
%TESTSINGLEROWHASNOSPREAD One row: no spread term, sigma from its residuals.
% 4 residuals of 0.3 mm give a sum of squares of 0.36 over 6 degrees of
% freedom, so sigma = sqrt(0.06).
% testCase supplies verification methods. This function has no output.

[pin, T_pin_ref] = makeSyntheticPin();
residuals = 0.3 * ones(4, 1);

uncertainty = estimatePinPoseUncertainty(pin, T_pin_ref, residuals, T_pin_ref);

testCase.verifyEqual(uncertainty.rowCount, 1);
testCase.verifyEqual(uncertainty.sigmaMm, sqrt(0.36 / 6), 'AbsTol', 1e-12);
testCase.verifyEqual(uncertainty.spreadCovariance, zeros(6), 'AbsTol', 1e-12);
testCase.verifyEqual(uncertainty.covariance, uncertainty.fitCovariance, 'AbsTol', 1e-15);
end


function testIdenticalRowsPoolToTheSameSigma(testCase)
%TESTIDENTICALROWSPOOLTOTHESAMESIGMA Repeating a row changes nothing.
% Averaging rows must not shrink the fit term: three identical rows give the
% same sigma and covariance as one row, and no spread.
% testCase supplies verification methods. This function has no output.

[pin, T_pin_ref] = makeSyntheticPin();
residuals = [0.2; 0.4; 0.3; 0.1];

single = estimatePinPoseUncertainty(pin, T_pin_ref, residuals, T_pin_ref);
pooled = estimatePinPoseUncertainty(pin, repmat(T_pin_ref, 1, 1, 3), repmat(residuals, 1, 3), T_pin_ref);

testCase.verifyEqual(pooled.rowCount, 3);
testCase.verifyEqual(pooled.sigmaMm, single.sigmaMm, 'AbsTol', 1e-12);
testCase.verifyEqual(pooled.fitCovariance, single.fitCovariance, 'RelTol', 1e-9);
testCase.verifyEqual(pooled.spreadCovariance, zeros(6), 'AbsTol', 1e-12);
end


function testSpreadOfTwoRowsAroundTheirMean(testCase)
%TESTSPREADOFTWOROWSAROUNDTHEIRMEAN Rows at +d and -d give a spread of d*d'.
% The two row poses are the used pose moved by a known wiggle d and by -d,
% in the same six-value convention, so the spread must be exactly d*d'.
% testCase supplies verification methods. This function has no output.

[pin, T_pin_ref] = makeSyntheticPin();
probe = estimatePinPoseUncertainty(pin, T_pin_ref, zeros(4, 1), T_pin_ref);
wiggle = [0.5; -0.2; 0.1; 0.004; -0.01; 0.002];
T_rows = cat(3, ...
    stateVectorToTMatrix( wiggle, T_pin_ref, probe.pivotPointRef), ...
    stateVectorToTMatrix(-wiggle, T_pin_ref, probe.pivotPointRef));

uncertainty = estimatePinPoseUncertainty(pin, T_rows, zeros(4, 2), T_pin_ref);

testCase.verifyEqual(uncertainty.spreadCovariance, wiggle * wiggle.', 'AbsTol', 1e-10);
testCase.verifyEqual(uncertainty.fitCovariance, zeros(6), 'AbsTol', 1e-15);
end


function testFitCovarianceMatchesRefitsOfNoisyMarkers(testCase)
%TESTFITCOVARIANCEMATCHESREFITSOFNOISYMARKERS Closed form agrees with simulation.
% Markers are measured 4000 times with 0.3 mm noise and refitted each time,
% exactly as the pipeline does. The scatter of those fitted poses must match
% fitCovariance for sigma = 0.3 mm. Residuals of sqrt(0.135) mm on all four
% markers give that sigma: 4 * 0.135 / 6 = 0.09.
% testCase supplies verification methods. This function has no output.

[pin, T_pin_ref] = makeSyntheticPin();
uncertainty = estimatePinPoseUncertainty(pin, T_pin_ref, sqrt(0.135) * ones(4, 1), T_pin_ref);
testCase.verifyEqual(uncertainty.sigmaMm, 0.3, 'AbsTol', 1e-12);

markersCT = pin.marker_centroids.';
T_CT_ref = T_pin_ref / pin.T_pin_CT;
markersRef = applyRigidTransform(markersCT, T_CT_ref);
randomStream = RandStream('mt19937ar', 'Seed', 7);
numberOfTrials = 4000;
wiggles = zeros(6, numberOfTrials);
for trialIndex = 1:numberOfTrials
    noisyMarkers = markersRef + 0.3 * randn(randomStream, 4, 3);
    T_CT_ref_fit = fitRigidTransform(markersCT, noisyMarkers);
    wiggles(:, trialIndex) = TMatrixToStateVector(T_CT_ref_fit, T_CT_ref, uncertainty.pivotPointRef);
end
simulatedCovariance = wiggles * wiggles.' / numberOfTrials;

% Compare the standard deviation of every wiggle: with 4000 trials they are
% known to about 1 %, so 5 % leaves room for chance and the linearisation.
testCase.verifyEqual(sqrt(diag(simulatedCovariance)), sqrt(diag(uncertainty.fitCovariance)), 'RelTol', 0.05);
end


%% Local helpers

function [pin, T_pin_ref] = makeSyntheticPin()
%MAKESYNTHETICPIN A pin cluster shaped like the real ones, and its pose in ref.
% pin       - Struct with marker_centroids (3x4, CT, mm) and T_pin_CT.
% T_pin_ref - 4x4 pin pose in ref.

markersCT = [ 10,  20, 300; ...
              55,  22, 305; ...
              12,  70, 298; ...
              40,  50, 330];
T_pin_CT = eye(4);
T_pin_CT(1:3, 1:3) = axang2rotm([1, 0.2, 0, deg2rad(20)]);
T_pin_CT(1:3, 4) = markersCT(1, :).';
pin = struct('marker_centroids', markersCT.', 'T_pin_CT', T_pin_CT);

T_pin_ref = eye(4);
T_pin_ref(1:3, 1:3) = axang2rotm([0.3, -0.5, 0.8, deg2rad(35)]);
T_pin_ref(1:3, 4) = [-230; 280; 40];
end
