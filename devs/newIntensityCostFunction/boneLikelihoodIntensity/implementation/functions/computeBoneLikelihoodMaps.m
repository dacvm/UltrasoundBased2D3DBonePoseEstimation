function maps = computeBoneLikelihoodMaps(imagePlanesRef, settings)
%COMPUTEBONELIKELIHOODMAPS Score every pixel of every image for how much it looks like a bone surface.
% The intensityBoneLikelihood cost reads, along the predicted bone line,
% a map that is high where the image looks like a bone surface. That map
% depends only on the image, not on the pose, so it is computed once per
% image before the optimization starts. This function computes it, and
% returns its parts too, so demos and checks can look at each part.
%
% The map is built from simple filters only; no pixel is ever labelled
% "bone" or "not bone", and no segmentation output is used. A bone surface
% is bright (an echo) and has nothing below it (bone blocks the beam, so
% the image under it is dark). The two parts score these two clues:
%
%   Reflection score R: is the pixel bright, like a bone echo?
%     The image is averaged along depth only (same column) with a Gaussian
%     of standard deviation sigma_d = h / sqrt(2 pi), where h is the bone
%     echo thickness. Then it is rescaled from the image's background level
%     b (its median) to its echo peak level p (a high percentile), and
%     clipped to [0, 1]:
%         R = clip((depth-averaged image - b) / (p - b))
%     The depth average makes a thin line score lower than an echo that is
%     at least h thick; with sigma_d = h / sqrt(2 pi) a thin line of
%     thickness tau peaks at about tau / h. The rescale uses the full 0-1
%     range for every image, whatever its gain.
%
%   Nothing-below score S: is the same column dark below the pixel?
%     The mean brightness mu of a window of length L in the same column,
%     starting a gap g below the pixel (the gap skips the bone band itself
%     and its trailing echoes), is compared with the tissue level
%         t = b + (p - b) h / L,
%     the mean the window has when it holds exactly one full echo:
%         S = clip(1 - (mu - b) / (t - b)).
%     A window of pure background gives S = 1; one full echo or more below
%     gives S = 0. Near the image bottom the window holds only the rows
%     inside the image; when fewer than L_min mm are left, there is too
%     little to judge and S = 1.
%
%   Bone likelihood B = R .* S, element by element.
%
%   Reach map B_hat: B is sharp, high only on the bone band. Read directly,
%     a predicted line a few mm off the bone reads 0 at every nearby pose,
%     and the optimizer gets no hint which way to move. B is therefore
%     blurred with a 2D Gaussian of width sigma_r and divided by its own
%     maximum, so the bone peak is back at 1:
%         B_hat = (G_sigma_r * B) / max(G_sigma_r * B)
%     sigma_r = 0 means no reach step: B_hat = B. B_hat is the only map the
%     cost reads, so it is stored in single precision (the cost only
%     interpolates it), which halves the memory of the prepared data.
%
% Inputs:
%   imagePlanesRef - Ultrasound plane struct array. Only image (stored as
%                    [column, row]), its size in mm (W, H) and in pixels
%                    (nCols, nRows) are used, so no segmentation result can
%                    enter the map.
%   settings       - Struct with boneEchoThicknessMm (h), echoPeakPercentile
%                    (percentile used for p), belowGapMm (g), belowWindowMm
%                    (L), belowWindowMinMm (L_min) and reachSigmaMm
%                    (sigma_r), lengths in mm; for example from
%                    defaultBoneLikelihoodSettings or config.cost.parameters.
%
% Output:
%   maps - 1-by-nPlanes struct array, element k for plane k, with fields
%            backgroundLevel   - b: median brightness of the image.
%            echoPeakLevel     - p: echoPeakPercentile of the brightness.
%            tissueLevel       - t: window mean that counts as one full
%                                echo below.
%            reflectionScore   - R, double in [0, 1].
%            nothingBelowScore - S, double in [0, 1].
%            boneLikelihood    - B = R .* S, double in [0, 1].
%            reachMap          - B_hat, single in [0, 1]: the map the cost
%                                reads.
%          All maps have the same [column, row] size as the image.

nPlanes = numel(imagePlanesRef);
maps    = repmat(struct('backgroundLevel', [], 'echoPeakLevel', [], 'tissueLevel', [], ...
    'reflectionScore', [], 'nothingBelowScore', [], 'boneLikelihood', [], 'reachMap', []), 1, nPlanes);

for planeIndex = 1:nPlanes
    plane         = imagePlanesRef(planeIndex);
    image         = double(plane.image);
    pixelWidthMm  = plane.W / plane.nCols;
    pixelHeightMm = plane.H / plane.nRows;

    % Two levels of this image set the scale of both scores. The median is
    % the background, because most of an ultrasound image is dark tissue;
    % a high percentile is the echo peak, because only the strongest echoes
    % (bone among them) reach it. Both are measured per image, so nothing is
    % tuned by hand when the gain changes.
    backgroundLevel = median(image(:));
    echoPeakLevel   = prctile(image(:), settings.echoPeakPercentile);

    % The tissue level is the window mean of exactly one full echo (h thick,
    % at level p) on background. It follows from b, p, h and L, so it adds
    % no setting of its own.
    tissueLevel = backgroundLevel + (echoPeakLevel - backgroundLevel) * ...
        settings.boneEchoThicknessMm / settings.belowWindowMm;

    % With the levels known, each clue is scored on its own, and a pixel
    % looks like a bone surface only when both are high.
    reflectionScore   = computeReflectionScore(image, pixelHeightMm, backgroundLevel, echoPeakLevel, settings);
    nothingBelowScore = computeNothingBelowScore(image, pixelHeightMm, backgroundLevel, tissueLevel, settings);
    boneLikelihood    = reflectionScore .* nothingBelowScore;

    % The sharp map gets its reach last, so the blur spreads the finished
    % bone evidence instead of the raw brightness.
    reachMap = computeReachMap(boneLikelihood, pixelWidthMm, pixelHeightMm, settings.reachSigmaMm);

    maps(planeIndex).backgroundLevel   = backgroundLevel;
    maps(planeIndex).echoPeakLevel     = echoPeakLevel;
    maps(planeIndex).tissueLevel       = tissueLevel;
    maps(planeIndex).reflectionScore   = reflectionScore;
    maps(planeIndex).nothingBelowScore = nothingBelowScore;
    maps(planeIndex).boneLikelihood    = boneLikelihood;
    maps(planeIndex).reachMap          = reachMap;
end
end


%%

function reflectionScore = computeReflectionScore(image, pixelHeightMm, backgroundLevel, echoPeakLevel, settings)
%COMPUTEREFLECTIONSCORE R: depth-averaged brightness, rescaled from b to p.
% image is one [column, row] image as double, pixelHeightMm its row height,
% backgroundLevel and echoPeakLevel are b and p, and settings holds
% boneEchoThicknessMm. reflectionScore has the image size, in [0, 1].

% The Gaussian width follows from the measured echo thickness. Averaging
% along depth only (sigma 0 across the width) keeps neighbouring columns
% apart, so a thin line is diluted by the dark rows above and below it,
% while an echo at least h thick keeps its level.
depthSigmaMm       = settings.boneEchoThicknessMm / sqrt(2 * pi);
depthAveragedImage = blurImageWithGaussian(image, 0, depthSigmaMm / pixelHeightMm);

% Rescaling maps the background to 0 and the echo peak to 1. Clipping keeps
% pixels darker than the background at 0 and saturated echoes at 1, so R
% is a score, not a brightness.
rescaledImage   = (depthAveragedImage - backgroundLevel) / (echoPeakLevel - backgroundLevel);
reflectionScore = min(max(rescaledImage, 0), 1);
end


function nothingBelowScore = computeNothingBelowScore(image, pixelHeightMm, backgroundLevel, tissueLevel, settings)
%COMPUTENOTHINGBELOWSCORE S: is the window below each pixel dark?
% image is one [column, row] image as double, pixelHeightMm its row height,
% backgroundLevel and tissueLevel are b and t, and settings holds
% belowGapMm, belowWindowMm and belowWindowMinMm. nothingBelowScore has the
% image size, in [0, 1].

nRows = size(image, 2);

% The window holds the rows deeper than the pixel by more than g and by at
% most g + L. In whole rows, that is from floor(g / row height) + 1 rows
% below the pixel to floor((g + L) / row height) rows below it. The offsets
% are the same for every pixel of the image.
firstWindowOffset = floor(settings.belowGapMm / pixelHeightMm) + 1;
lastWindowOffset  = floor((settings.belowGapMm + settings.belowWindowMm) / pixelHeightMm);

% Every pixel starts at S = 1, the value it keeps when its window is too
% short to judge (near the image bottom).
nothingBelowScore = ones(size(image));

% All pixels of one row share the same window rows, so each row is scored
% for every column at once.
for row = 1:nRows
    % Near the bottom the window is cut off at the last image row, and
    % only the rows inside the image are averaged. When less than L_min is
    % left, the score stays 1.
    windowRows     = (row + firstWindowOffset):min(row + lastWindowOffset, nRows);
    windowLengthMm = numel(windowRows) * pixelHeightMm;
    if windowLengthMm < settings.belowWindowMinMm
        continue;
    end

    % The window mean, compared with the background and the tissue level:
    % background below gives 1, one full echo below gives 0, and clipping
    % keeps brighter windows at 0.
    windowMean = mean(image(:, windowRows), 2);
    nothingBelowScore(:, row) = min(max(1 - (windowMean - backgroundLevel) / (tissueLevel - backgroundLevel), 0), 1);
end
end


function reachMap = computeReachMap(boneLikelihood, pixelWidthMm, pixelHeightMm, reachSigmaMm)
%COMPUTEREACHMAP B_hat: B blurred in 2D by sigma_r and rescaled to a peak of 1.
% boneLikelihood is B of one image as double, pixelWidthMm and
% pixelHeightMm its pixel size, and reachSigmaMm is sigma_r. reachMap has
% the image size, single, in [0, 1].

% sigma_r = 0 is the "off" value for comparisons: the sharp map is used as
% it is, without rescaling.
if reachSigmaMm == 0
    reachMap = single(boneLikelihood);
    return;
end

% The blur gives the pull from a distance: a line a few mm off the bone
% still reads part of the bone evidence. sigma_r is in mm, so each image
% axis gets its own width in pixels (the pixels are not square).
blurredLikelihood = blurImageWithGaussian(boneLikelihood, reachSigmaMm / pixelWidthMm, reachSigmaMm / pixelHeightMm);

% The blur also lowers the bone peak. Dividing by the image's own maximum
% brings it back to 1, so the cost uses the full 0-1 range. The maximum is
% a statistic of the whole image, like b and p, not a decision about any
% pixel.
reachMap = single(blurredLikelihood / max(blurredLikelihood(:)));
end
