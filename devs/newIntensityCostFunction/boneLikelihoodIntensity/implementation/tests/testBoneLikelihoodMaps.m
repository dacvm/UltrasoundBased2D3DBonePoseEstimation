function tests = testBoneLikelihoodMaps
%TESTBONELIKELIHOODMAPS Test the per-image bone-likelihood maps on synthetic images.
% The map function turns each ultrasound image into scores in [0, 1]. The
% tests use small synthetic images whose answers can be worked out by
% hand, so they need no data files and no ground truth. They follow the
% test plan in ../../notes.md (tests 1 to 6 and 11). The Gaussian blur copy
% that the maps are built on is tested here too.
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


%% GAUSSIAN BLUR

function testBlurMatchesFrameworkBlur(testCase)
%TESTBLURMATCHESFRAMEWORKBLUR The dev blur must equal the framework blur.
% With the same sigma in mm on both axes, blurImageWithGaussian must give
% exactly what smoothUltrasoundImages gives, so swapping one for the other
% in the move phase changes nothing.

% Non-square pixels (0.2 mm wide, 0.1 mm high) and a random image make any
% swapped axis or wrong scale show up.
plane   = struct('W', 10, 'H', 10, 'nCols', 50, 'nRows', 100, 'image', rand(50, 100) * 255);
sigmaMm = 0.7;

expected = smoothUltrasoundImages(plane, sigmaMm);
actual   = blurImageWithGaussian(plane.image, sigmaMm / 0.2, sigmaMm / 0.1);

verifyEqual(testCase, actual, expected{1}, 'AbsTol', 1e-10);
end


function testBlurAlongDepthOnlyKeepsSidewaysPattern(testCase)
%TESTBLURALONGDEPTHONLYKEEPSSIDEWAYSPATTERN A depth-only blur must not mix columns.
% The reflection score blurs along depth only. An image that changes only
% across the width (every column constant along depth) must come out
% unchanged, also at the top and bottom borders.

columnLevels = (1:40).';                       % one level per column
image        = repmat(columnLevels, 1, 60);    % [column, row]: constant along depth

blurred = blurImageWithGaussian(image, 0, 3);

verifyEqual(testCase, blurred, image, 'AbsTol', 1e-10);
end


%% REFLECTION SCORE R

function testLevelsAreMedianAndPeakPercentile(testCase)
%TESTLEVELSAREMEDIANANDPEAKPERCENTILE b and p must come from the image itself.
% In the test image most pixels are background (16) and 5% are full
% echoes (255), so the median is 16 and the 99.9th percentile is 255.

maps = computeBoneLikelihoodMaps(makeReflectionTestPlane(), defaultBoneLikelihoodSettings());

verifyEqual(testCase, maps.backgroundLevel, 16);
verifyEqual(testCase, maps.echoPeakLevel, 255);
end


function testThickBandScoresOneAndThinLineAboutTauOverH(testCase)
%TESTTHICKBANDSCORESONEANDTHINLINEABOUTTAUOVERH R must tell thick echoes from thin lines.
% With sigma_d = h / sqrt(2 pi) the depth average gives, at the peak:
%   - a band at least 2h thick: R of about 1;
%   - a band exactly h thick: R = erf(h / (2 sqrt(2) sigma_d)), about 0.79;
%   - a line of thickness tau much smaller than h: R of about tau / h.
% The test image holds all three, in separate columns, at the same
% brightness (255), so only their thickness differs.

settings = defaultBoneLikelihoodSettings();
plane    = makeReflectionTestPlane();
maps     = computeBoneLikelihoodMaps(plane, settings);

hMm           = settings.boneEchoThicknessMm;
pixelHeightMm = plane.H / plane.nRows;
depthSigmaMm  = hMm / sqrt(2 * pi);

thickBandPeak = max(maps.reflectionScore(10, :));
hBandPeak     = max(maps.reflectionScore(35, :));
thinLinePeak  = max(maps.reflectionScore(25, :));

verifyGreaterThan(testCase, thickBandPeak, 0.999);
verifyEqual(testCase, hBandPeak, erf(hMm / (2 * sqrt(2) * depthSigmaMm)), 'AbsTol', 0.02);
verifyEqual(testCase, thinLinePeak, pixelHeightMm / hMm, 'RelTol', 0.03);
end


function testReflectionScoreHasImageSizeAndUnitRange(testCase)
%TESTREFLECTIONSCOREHASIMAGESIZEANDUNITRANGE R must match the image and lie in [0, 1].
% The cost reads R with the same pixel positions as the image, so the two
% must have the same [column, row] size. Noise below the background and
% saturated echoes must be clipped into [0, 1].

plane       = makeReflectionTestPlane();
plane.image = plane.image + 40 * randn(size(plane.image));   % values below 0 and above 255
maps        = computeBoneLikelihoodMaps(plane, defaultBoneLikelihoodSettings());

verifyEqual(testCase, size(maps.reflectionScore), size(plane.image));
verifyGreaterThanOrEqual(testCase, min(maps.reflectionScore(:)), 0);
verifyLessThanOrEqual(testCase, max(maps.reflectionScore(:)), 1);
end


%%

function plane = makeReflectionTestPlane()
%MAKEREFLECTIONTESTPLANE Synthetic image with a thick band, a thin line and an h-thick band.
% The image is 40 columns by 400 rows of 0.05 mm (20 mm deep), background
% 16, stored as [column, row] like the real images. Only the fields the
% map function reads are set, which also shows that the maps need nothing
% but the image and its size.
%   columns  1-20: a 2 mm band at 255 (rows 101-140), 5% of all pixels;
%   columns 21-30: a one-row line at 255 (row 200), tau = 0.05 mm;
%   columns 31-40: a 0.4 mm band at 255 (rows 251-258), exactly h thick.

image = 16 * ones(40, 400);
image(1:20, 101:140)  = 255;
image(21:30, 200)     = 255;
image(31:40, 251:258) = 255;

plane = struct('W', 4, 'H', 20, 'nCols', 40, 'nRows', 400, 'image', image);
end
