function progressMetrics = calculateOptimizationProgressMetrics(runFolder, data, validationData)
%CALCULATEOPTIMIZATIONPROGRESSMETRICS Measure the best pose of every CMA-ES generation.
% This function reads the CMA-ES log of one finished run and computes, for
% the best candidate pose of every generation, the errors against the
% ground truth and the registration residual.
%
% Why it is needed:
%   The final result of a run tells where the optimizer ended, but not how
%   it got there. Following the metrics generation by generation shows, for
%   example, whether the error was still dropping when the budget ran out,
%   or whether the residual kept falling while the ground-truth error stopped
%   improving (the cost prefers a pose that is not the ground truth).
%
%   The metrics are computed afterwards from the log, so the cost function
%   and the optimizer stay untouched and the run is not slowed down.
%
% Which pose is used per generation:
%   CMA-ES writes outcmaesxrecentbest.dat in the run folder: one row per
%   generation with the best candidate pose of that generation. That pose
%   is used here. Two details of this external log (we cannot change it):
%     - Its fitness column does not belong to the logged pose (the CMA-ES
%       code itself marks this as a TODO), so the cost is not read from it.
%     - The pose is written with 7 significant digits, which is far finer
%       than the errors we look at.
%   The best pose of a generation can be worse than that of an earlier
%   generation, so the curves are not always falling.
%
% Inputs:
%   runFolder      - Folder of one CMA-ES run, optimizationResult.run.runFolder.
%   data           - Prepared optimization data used for that run.
%   validationData - Matching ground-truth data.
%
% Output:
%   progressMetrics - Table with one row per generation and the columns:
%                     generation, functionEvaluations (evaluations used so far),
%                     surfaceRmseMm, translationErrorMm, rotationErrorDeg,
%                     registrationResidualRmseMm (see calculatePoseAccuracyMetrics).

%% READ THE BEST POSE OF EVERY GENERATION

% Each data row is: generation, evaluations, fitness, 0, 0, then the six
% pose values [vx vy vz wx wy wz]. The first line is a "%" comment header,
% which load skips.
logFilePath = fullfile(runFolder, 'outcmaesxrecentbest.dat');
logRows     = load(logFilePath, '-ascii');

generation          = logRows(:, 1);
functionEvaluations = logRows(:, 2);
bestPoseVectors     = logRows(:, 6:11);

%% MEASURE EACH POSE

numberOfGenerations        = numel(generation);
surfaceRmseMm              = zeros(numberOfGenerations, 1);
translationErrorMm         = zeros(numberOfGenerations, 1);
rotationErrorDeg           = zeros(numberOfGenerations, 1);
registrationResidualRmseMm = zeros(numberOfGenerations, 1);

for generationIndex = 1:numberOfGenerations
    poseVector  = bestPoseVectors(generationIndex, :).';
    poseMetrics = calculatePoseAccuracyMetrics(poseVector, data, validationData);

    surfaceRmseMm(generationIndex)              = poseMetrics.surfaceRmseMm;
    translationErrorMm(generationIndex)         = poseMetrics.translationErrorMm;
    rotationErrorDeg(generationIndex)           = poseMetrics.rotationErrorDeg;
    registrationResidualRmseMm(generationIndex) = poseMetrics.registrationResidualRmseMm;
end

progressMetrics = table(generation, functionEvaluations, surfaceRmseMm, translationErrorMm, ...
                        rotationErrorDeg, registrationResidualRmseMm);
end
