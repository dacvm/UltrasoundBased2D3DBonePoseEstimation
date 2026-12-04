function figureHandle = plotCostSlices(slicesList, curveLabels, titleText, markerOffsets)
%PLOTCOSTSLICES Plot cost slices of one or more cost variants in a 2-by-3 figure.
% Several demos compare cost variants on the same slices: the current
% intensityLine cost against the new one, or the new cost for several
% settings. Their cost levels differ (each variant has its own scale), so
% every curve is drawn relative to its own cost at the slice centre: each
% curve passes through 0 at the centre, and its height away from the centre
% is how much worse those poses are. A curve that rises on both sides
% means the centre is a valley bottom; the steeper and wider the rise, the
% better the optimizer is guided back to the centre.
%
% Display only: this function computes nothing about the cost.
%
% Inputs:
%   slicesList    - 1-by-K cell of slice structs from computeCostSlices,
%                   all made with the same offsets.
%   curveLabels   - 1-by-K cell of legend labels, one per slice struct.
%   titleText     - Figure title.
%   markerOffsets - 6-by-1 offsets (mm for 1-3, degrees for 4-6) to mark on
%                   each axis with a dashed line, for example where the
%                   coarse start pose lies. [] draws no marker.
%
% Output:
%   figureHandle  - Handle of the new figure.

figureHandle = figure('Name', titleText, 'Color', 'w');
sliceLayout  = tiledlayout(2, 3, 'TileSpacing', 'compact');

% One panel per pose axis, with every cost variant drawn in it so they
% can be compared side by side on the same offsets.
for axisIndex = 1:6
    nexttile;
    hold on;

    % Subtracting the centre cost lines all curves up at 0 at the centre.
    % The centre is the middle column, because the slice offsets run
    % symmetrically from -range to +range with an odd number of points.
    for curveIndex = 1:numel(slicesList)
        slices      = slicesList{curveIndex};
        centreIndex = (size(slices.offsetsPerAxis, 2) + 1) / 2;
        costRise    = slices.costPerAxis(axisIndex, :) - slices.costPerAxis(axisIndex, centreIndex);
        plot(slices.offsetsPerAxis(axisIndex, :), costRise, '-o', 'MarkerSize', 3, 'LineWidth', 1.2);
    end

    % The dashed line shows where a pose of interest (such as the start
    % pose) lies along this axis, so the reader can see whether the
    % valley still rises that far out.
    if ~isempty(markerOffsets)
        xline(markerOffsets(axisIndex), '--k', 'HandleVisibility', 'off');
    end

    % Axis labels on every panel, since each panel has its own unit.
    hold off;
    grid on;
    xlabel(slicesList{1}.axisNames{axisIndex});
    ylabel('cost - cost at centre');
end

% One shared legend and title keep the six panels uncluttered.
sharedLegend = legend(curveLabels, 'Interpreter', 'none', 'Orientation', 'horizontal');
sharedLegend.Layout.Tile = 'north';
title(sliceLayout, titleText, 'Interpreter', 'none');
end
