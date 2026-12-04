function maps = computeBoneLikelihoodMaps(imagePlanesRef, settings)
%COMPUTEBONELIKELIHOODMAPS Score every pixel of every image for how much it looks like a bone surface.
% The intensityBoneLikelihood cost reads, along the predicted bone line,
% a map that is high where the image looks like a bone surface. That map
% depends only on the image, not on the pose, so it is computed once per
% image before the optimization starts. This function computes it, and
% returns its parts too, so demos and checks can look at each part.
%
% The map is built from simple filters only; no pixel is ever labelled
% "bone" or "not bone", and no segmentation output is used. Its parts:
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
% Inputs:
%   imagePlanesRef - Ultrasound plane struct array. Only image (stored as
%                    [column, row]), H (image height in mm) and nRows are
%                    used, so no segmentation result can enter the map.
%   settings       - Struct with boneEchoThicknessMm (h, mm) and
%                    echoPeakPercentile (percentile used for p), for
%                    example from defaultBoneLikelihoodSettings or
%                    config.cost.parameters.
%
% Output:
%   maps - 1-by-nPlanes struct array, element k for plane k, with fields
%            backgroundLevel - b: median brightness of the image.
%            echoPeakLevel   - p: echoPeakPercentile of the brightness.
%            reflectionScore - R as double in [0, 1], same [column, row]
%                              size as the image.

nPlanes = numel(imagePlanesRef);
maps    = repmat(struct('backgroundLevel', [], 'echoPeakLevel', [], 'reflectionScore', []), 1, nPlanes);

% The depth Gaussian follows from the measured echo thickness. Its width
% is the same in mm for every image, but each image may have its own pixel
% height, so it is turned into rows inside the loop.
depthSigmaMm = settings.boneEchoThicknessMm / sqrt(2 * pi);

for planeIndex = 1:nPlanes
    plane = imagePlanesRef(planeIndex);
    image = double(plane.image);

    % Two levels of this image set the scale of R. The median is the
    % background, because most of an ultrasound image is dark tissue; a
    % high percentile is the echo peak, because only the strongest echoes
    % (bone among them) reach it. Both are measured per image, so nothing
    % is tuned by hand when the gain changes.
    backgroundLevel = median(image(:));
    echoPeakLevel   = prctile(image(:), settings.echoPeakPercentile);

    % Averaging along depth only (sigma 0 across the width) keeps
    % neighbouring columns apart, so a thin line is diluted by the dark rows
    % above and below it, while an echo at least h thick keeps its level.
    pixelHeightMm      = plane.H / plane.nRows;
    depthAveragedImage = blurImageWithGaussian(image, 0, depthSigmaMm / pixelHeightMm);

    % Rescaling maps the background to 0 and the echo peak to 1. Clipping
    % keeps pixels darker than the background at 0 and saturated echoes at
    % 1, so R is a score, not a brightness.
    rescaledImage   = (depthAveragedImage - backgroundLevel) / (echoPeakLevel - backgroundLevel);
    reflectionScore = min(max(rescaledImage, 0), 1);

    maps(planeIndex).backgroundLevel = backgroundLevel;
    maps(planeIndex).echoPeakLevel   = echoPeakLevel;
    maps(planeIndex).reflectionScore = reflectionScore;
end
end
