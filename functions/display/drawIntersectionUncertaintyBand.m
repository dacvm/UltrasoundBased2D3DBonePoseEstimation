function bandHandles = drawIntersectionUncertaintyBand(imageAxes, band, du, dv)
%DRAWINTERSECTIONUNCERTAINTYBAND Shade the bone-pose uncertainty band on an image.
%   BANDHANDLES = DRAWINTERSECTIONUNCERTAINTYBAND(IMAGEAXES, BAND, DU, DV)
%   draws the depth band of one intersection as a light, semi-transparent
%   area on the ultrasound image already shown in IMAGEAXES, in millimetres.
%
%   Both intersection browsers show the band the same way, so the drawing
%   lives here once. It is drawn before the intersection line, so the line
%   stays on top and the band reads as "where the line could plausibly be".
%   The band can have gaps (columns where it is not defined); each run of
%   neighbouring columns becomes its own shape, so a gap is never bridged by
%   a straight edge across columns without a band.
%
%   Inputs:
%       imageAxes - Axes that already show the image in millimetres of the
%                   image plane (width along x, depth along y, origin at the
%                   first pixel centre).
%       band      - Intersection uncertainty record with fields isValid,
%                   columns, upperRow and lowerRow (see
%                   computeIntersectionDepthBand).
%       du, dv    - Raster cell size W/nCols and H/nRows (mm), the sizes
%                   computeIntersectionDepthBand used to store columns and
%                   rows (column = u / du + 1, row = v / dv + 1).
%
%   Output:
%       bandHandles - Array of the patch objects drawn, empty when the band
%                     is invalid.

% An invalid band has nothing to draw; the Row details box says why.
bandHandles = gobjects(0);
if ~band.isValid
    return
end

% The band is stored in column and row units, so it is first turned back
% into the millimetres it was computed in, by inverting the stored mapping.
widthMm = (band.columns - 1) * du;
upperMm = (band.upperRow - 1) * dv;
lowerMm = (band.lowerRow - 1) * dv;

% Neighbouring columns belong to one shape. A jump of more than one column
% starts a new run, so each run's start and end indices are found first.
columnSteps = diff(band.columns);
runStarts = [1, find(columnSteps > 1) + 1];
runEnds   = [find(columnSteps > 1), numel(band.columns)];

% Each run is outlined along its shallow edge from left to right and back
% along its deep edge, which closes it into one filled shape. Clicks pass
% through, so selecting and rotating in the browser are not affected.
for runIndex = 1:numel(runStarts)
    runRange = runStarts(runIndex):runEnds(runIndex);
    bandHandles(end + 1) = patch(imageAxes, ...
        [widthMm(runRange), fliplr(widthMm(runRange))], ...
        [upperMm(runRange), fliplr(lowerMm(runRange))], ...
        [0.30, 0.85, 1.00], ...
        'FaceAlpha', 0.35, ...
        'EdgeColor', 'none', ...
        'HitTest', 'off', ...
        'PickableParts', 'none', ...
        'Tag', 'plot_browser_uncertainty_band'); %#ok<AGROW>
end
end
