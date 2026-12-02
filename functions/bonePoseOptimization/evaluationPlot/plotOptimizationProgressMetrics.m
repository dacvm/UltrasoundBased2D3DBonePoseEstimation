function figureHandle = plotOptimizationProgressMetrics(progressMetrics, groundTruthResidualRmseMm)
%PLOTOPTIMIZATIONPROGRESSMETRICS Plot how the pose metrics change during one run.
% This plot shows four panels against the number of cost evaluations used:
% surface RMSE, translation error and rotation error against the ground
% truth, and the registration residual against the measured points. Each
% point is the best candidate pose of one CMA-ES generation.
%
% Why it is needed:
%   It shows how one optimization run reached its result: how fast the
%   errors dropped, whether they were still dropping when the budget ran
%   out, and whether a smaller residual (better fit to the data) also meant
%   a smaller error against the ground truth.
%
%   Reference lines make the panels easy to read:
%     - 1 mm (surface RMSE, translation) and 1 deg (rotation): the targets
%       used in the sweep evaluation.
%     - The residual at the ground-truth pose: if the optimizer fits the
%       points clearly better than the ground truth does, the remaining
%       error is not only an optimizer problem.
%
% Inputs:
%   progressMetrics           - Table from calculateOptimizationProgressMetrics.
%   groundTruthResidualRmseMm - Registration residual at the ground-truth pose (mm).
%
% Output:
%   figureHandle              - Handle to the created MATLAB figure.

style = getEvaluationPlotStyle();
figureHandle = createEvaluationFigure('Optimization Progress Metrics', style.figureSizeCm, style);
layout = tiledlayout(figureHandle, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

% All four panels share the same x-axis: cost evaluations used so far.
evaluationsUsed = progressMetrics.functionEvaluations;

% Panel 1: surface RMSE against the ground truth, with the 1 mm target.
surfaceAxes = nexttile(layout);
plot(surfaceAxes, evaluationsUsed, progressMetrics.surfaceRmseMm, '.-', 'DisplayName', 'Best pose of generation');
addReferenceLine(surfaceAxes, progressMetrics.surfaceRmseMm, 1, '1 mm target');
ylabel(surfaceAxes, 'Surface RMSE vs GT (mm)');

% Panel 2: translation error against the ground truth, with the 1 mm target.
translationAxes = nexttile(layout);
plot(translationAxes, evaluationsUsed, progressMetrics.translationErrorMm, '.-', 'DisplayName', 'Best pose of generation');
addReferenceLine(translationAxes, progressMetrics.translationErrorMm, 1, '1 mm target');
ylabel(translationAxes, 'Translation error (mm)');

% Panel 3: rotation error against the ground truth, with the 1 deg target.
rotationAxes = nexttile(layout);
plot(rotationAxes, evaluationsUsed, progressMetrics.rotationErrorDeg, '.-', 'DisplayName', 'Best pose of generation');
addReferenceLine(rotationAxes, progressMetrics.rotationErrorDeg, 1, '1 deg target');
ylabel(rotationAxes, 'Rotation error (deg)');

% Panel 4: residual to the measured points, with the residual at the
% ground-truth pose as reference.
residualAxes = nexttile(layout);
plot(residualAxes, evaluationsUsed, progressMetrics.registrationResidualRmseMm, '.-', 'DisplayName', 'Best pose of generation');
addReferenceLine(residualAxes, progressMetrics.registrationResidualRmseMm, groundTruthResidualRmseMm, ...
                 sprintf('at GT pose: %.2f mm', groundTruthResidualRmseMm));
ylabel(residualAxes, 'Residual RMSE (mm)');

% Linear axes, so equal steps on the axis mean equal changes in mm or
% degrees. Grid lines help reading values.
for panelAxes = [surfaceAxes, translationAxes, rotationAxes, residualAxes]
    grid(panelAxes, 'on');
    xlabel(panelAxes, 'Cost evaluations');
end

addEvaluationFigureTitle(layout, 'Optimization progress', ...
    'Best pose of each CMA-ES generation; GT errors valid only if the ground truth is accurate', style);
end


function addReferenceLine(panelAxes, plottedValues, referenceValue, referenceLabel)
%ADDREFERENCELINE Draw a dashed reference line and keep it inside the axes.
% yline does not widen the axis limits, so a target such as 1 mm would be
% invisible while all errors are still above it. This helper sets the
% y-limits to cover both the plotted values and the reference value.
%
% The line is named in a small legend rather than with a text label on the
% line, because yline labels do not show up in the saved .png files.
%
% Inputs:
%   panelAxes      - Axes of one panel.
%   plottedValues  - The values plotted in that panel.
%   referenceValue - Height of the reference line.
%   referenceLabel - Legend text for the line.

yline(panelAxes, referenceValue, '--', 'DisplayName', referenceLabel);
legend(panelAxes, 'Location', 'best');

% Errors and residuals cannot be negative, so the axis starts at zero. A
% 10% margin keeps the highest point off the top edge.
highestValue = max([plottedValues(:); referenceValue]);
ylim(panelAxes, [0, highestValue * 1.1]);
end
