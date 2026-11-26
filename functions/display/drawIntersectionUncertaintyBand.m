function bandHandles = drawIntersectionUncertaintyBand(imageAxes, band)
%DRAWINTERSECTIONUNCERTAINTYBAND Shade the bone-pose uncertainty band on an image.
%   BANDHANDLES = DRAWINTERSECTIONUNCERTAINTYBAND(IMAGEAXES, BAND) draws the
%   depth band of one intersection as a light, semi-transparent area on the
%   ultrasound image already shown in IMAGEAXES.
%
%   Both intersection browsers show the band the same way, so the drawing
%   lives here once. It is drawn before the intersection line, so the line
%   stays on top and the band reads as "where the line could plausibly be".
%   The band can have gaps (columns where it is not defined); each run of
%   neighbouring columns becomes its own shape, so a gap is never bridged by
%   a straight edge across columns without a band.
%
%   Inputs:
%       imageAxes - Axes that already show the image in row/column pixel
%                   coordinates (as drawn with imagesc).
%       band      - Intersection uncertainty record with fields isValid,
%                   columns, upperRow and lowerRow (see
%                   computeIntersectionDepthBand).
%
%   Output:
%       bandHandles - Array of the patch objects drawn, empty when the band
%                     is invalid.

% An invalid band has nothing to draw; the Row details box says why.
bandHandles = gobjects(0);
if ~band.isValid
    return
end

% Neighbouring columns belong to one shape. A jump of more than one column
% starts a new run, so each run's start and end indices are found first.
columnSteps = diff(band.columns);
runStarts = [1, find(columnSteps > 1) + 1];
runEnds   = [find(columnSteps > 1), numel(band.columns)];

% Each run is outlined along its shallow edge from left to right and back
% along its deep edge, which closes it into one filled shape. Clicks pass
% through, so selecting and rotating in the browser are not affected.
for runIndex = 1:numel(runStarts)
    runColumns = band.columns(runStarts(runIndex):runEnds(runIndex));
    runUpper   = band.upperRow(runStarts(runIndex):runEnds(runIndex));
    runLower   = band.lowerRow(runStarts(runIndex):runEnds(runIndex));
    bandHandles(end + 1) = patch(imageAxes, ...
        [runColumns, fliplr(runColumns)], [runUpper, fliplr(runLower)], ...
        [0.30, 0.85, 1.00], ...
        'FaceAlpha', 0.35, ...
        'EdgeColor', 'none', ...
        'HitTest', 'off', ...
        'PickableParts', 'none', ...
        'Tag', 'plot_browser_uncertainty_band'); %#ok<AGROW>
end
end
