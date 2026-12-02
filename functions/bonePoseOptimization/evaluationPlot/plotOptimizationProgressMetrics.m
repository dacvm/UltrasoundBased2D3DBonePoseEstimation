function figureHandle = plotOptimizationProgressMetrics(progressMetrics, poseMetricsTable, bestPoseEvaluation)
%PLOTOPTIMIZATIONPROGRESSMETRICS Plot how the pose metrics change during one run.
% This plot shows four panels against the number of cost evaluations used:
% surface RMSE, translation error and rotation error against the ground
% truth, and the registration residual against the measured points.
%
% What each panel shows:
%   - A line from the start pose (at 0 evaluations) through the best
%     candidate pose of every CMA-ES generation. Without the start point,
%     the first and largest improvement would not be visible.
%   - A marker for the best pose that the run reports as its result, at the
%     evaluation where CMA-ES found it. The best pose of the whole run can
%     come from an earlier generation than the last one, so the end of the
%     line is not always the reported result; the marker shows which it is.
%   - A dashed reference line: 1 mm (surface RMSE, translation) and 1 deg
%     (rotation) are the targets used in the sweep evaluation; in the
%     residual panel it is the residual at the ground-truth pose. If the
%     optimizer fits the points clearly better than the ground truth does,
%     the remaining error is not only an optimizer problem.
%
% Why it is needed:
%   It shows how one optimization run reached its result: how fast the
%   errors dropped, whether they were still dropping when the budget ran
%   out, and whether a smaller residual (better fit to the data) also meant
%   a smaller error against the ground truth.
%
% Inputs:
%   progressMetrics    - Table from calculateOptimizationProgressMetrics.
%   poseMetricsTable   - Table with the rows 'Start', 'Best' and
%                        'GroundTruth' and one column per metric (the fields
%                        of calculatePoseAccuracyMetrics), as built by
%                        main_bonePoseOptimization_oneSweep.m.
%   bestPoseEvaluation - Evaluation number at which CMA-ES found the best
%                        pose (optimizationResult.cmaes.bestever.evals).
%
% Output:
%   figureHandle       - Handle to the created MATLAB figure.

style = getEvaluationPlotStyle();
figureHandle = createEvaluationFigure('Optimization Progress Metrics', style.figureSizeCm, style);
layout = tiledlayout(figureHandle, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

% Every panel follows the same recipe, so one helper draws a panel and the
% four calls below only say which metric goes where, in which unit, and
% where its reference line sits.
groundTruthResidualRmseMm = poseMetricsTable{'GroundTruth', 'registrationResidualRmseMm'};

firstPanelAxes = nexttile(layout);
drawMetricPanel(firstPanelAxes, 'surfaceRmseMm', 'Surface RMSE vs GT', 'mm', ...
                progressMetrics, poseMetricsTable, bestPoseEvaluation, 1);
drawMetricPanel(nexttile(layout), 'translationErrorMm', 'Translation error', 'mm', ...
                progressMetrics, poseMetricsTable, bestPoseEvaluation, 1);
drawMetricPanel(nexttile(layout), 'rotationErrorDeg', 'Rotation error', 'deg', ...
                progressMetrics, poseMetricsTable, bestPoseEvaluation, 1);
drawMetricPanel(nexttile(layout), 'registrationResidualRmseMm', 'Residual RMSE', 'mm', ...
                progressMetrics, poseMetricsTable, bestPoseEvaluation, groundTruthResidualRmseMm);

% One legend below all panels: a legend inside each panel covered the
% curves. The three items mean the same in every panel, so one is enough.
sharedLegend = legend(firstPanelAxes, 'Orientation', 'horizontal');
sharedLegend.Layout.Tile = 'south';

addEvaluationFigureTitle(layout, 'Optimization progress', ...
    'GT errors are valid only if the ground truth is accurate', style);
end


function drawMetricPanel(panelAxes, metricName, metricLabel, unitText, progressMetrics, poseMetricsTable, bestPoseEvaluation, referenceValue)
%DRAWMETRICPANEL Draw one metric over the run, with the result and a reference line.
%
% Inputs:
%   panelAxes          - Axes of this panel.
%   metricName         - Column name of the metric in both tables.
%   metricLabel        - Readable name of the metric, used in the y-axis label.
%   unitText           - Unit of the metric ('mm' or 'deg').
%   progressMetrics    - Per-generation table (see the main function).
%   poseMetricsTable   - Start/Best/GroundTruth table (see the main function).
%   bestPoseEvaluation - Evaluation at which the best pose was found.
%   referenceValue     - Height of the dashed reference line.

% The line starts at the start pose (0 evaluations used) and continues
% with the best pose of every generation.
evaluationsUsed = [0; progressMetrics.functionEvaluations];
metricValues    = [poseMetricsTable{'Start', metricName}; progressMetrics.(metricName)];
plot(panelAxes, evaluationsUsed, metricValues, '.-', 'DisplayName', 'Start, then best per generation');
hold(panelAxes, 'on');

% Mark the reported result where CMA-ES found it. Its value goes in the
% panel title, so it can be read without hovering over the marker.
bestValue = poseMetricsTable{'Best', metricName};
plot(panelAxes, bestPoseEvaluation, bestValue, 'p', ...
     'MarkerSize', 12, ...
     'MarkerFaceColor', [0.85 0 0], ...
     'MarkerEdgeColor', [0.85 0 0], ...
     'DisplayName', 'Reported best pose');
title(panelAxes, sprintf('Reported best: %.2f %s', bestValue, unitText));

% The reference line is named in the shared legend rather than with a
% text label on the line, because yline labels do not show up in the
% saved .png files.
yline(panelAxes, referenceValue, '--', 'DisplayName', 'Target, or residual at GT');

% Linear axes, so equal steps mean equal changes in mm or degrees. yline
% does not widen the axis limits, so the limits are set to include the
% reference line. Errors and residuals cannot be negative, so the axis
% starts at zero; a 10% margin keeps the highest point off the top edge.
highestValue = max([metricValues; referenceValue]);
ylim(panelAxes, [0, highestValue * 1.1]);
grid(panelAxes, 'on');
xlabel(panelAxes, 'Cost evaluations');
ylabel(panelAxes, sprintf('%s (%s)', metricLabel, unitText));
end
