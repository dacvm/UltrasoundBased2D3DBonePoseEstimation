function result = runCMAESWithCost(costFunctionName, data, config, optimizerSettings, runFolder)
%RUNCMAESWITHCOST Run one CMA-ES bone-pose search with a cost function chosen by name.
% The framework runs CMA-ES through runBonePoseOptimization, which always
% calls bonePoseCostFunction, and that dispatcher only knows the cost
% models registered in functions/. The new cost is not registered during
% development, so this function makes the same CMA-ES call with the cost
% function's own name instead. Everything else follows
% runBonePoseOptimization: the same search space (bounded pose vector
% around data.T_CT_ref_initial), the same CMA-ES options, the same
% progress file, and the run folder as the working folder.
% In the move phase this function is dropped: once the model is
% registered, runBonePoseOptimization does exactly this.
%
% Inputs:
%   costFunctionName  - Name of the cost function, for example
%                       'cost_intensityBoneLikelihood' or
%                       'cost_intensityLine'. It is called as
%                       cost(poseVector, data, config).
%   data              - Prepared data for that cost (including its
%                       data.extra fields).
%   config            - Run config with the cost settings in
%                       config.cost.parameters.
%   optimizerSettings - Struct with translationBoundMm, rotationBoundDeg,
%                       translationSigmaMm, rotationSigmaDeg,
%                       populationSize, maxFunctionEvaluations,
%                       parforWorkers and seed, with the same meaning as
%                       config.optimizer in the framework.
%   runFolder         - Empty folder for this run. CMA-ES writes its logs
%                       and its progress file there.
%
% Output:
%   result - Struct with bestPoseVector (6-by-1), bestCost, T_CT_ref_best,
%            functionEvaluations, stopFlag (CMA-ES stop reasons) and
%            runFolder.

%% BUILD THE SEARCH SPACE

% The pose vector is [vx; vy; vz; wx; wy; wz]: mm, then radians. The
% bounds keep the search near the start pose; sigma is the starting spread.
rotationBoundRad = deg2rad(optimizerSettings.rotationBoundDeg);
rotationSigmaRad = deg2rad(optimizerSettings.rotationSigmaDeg);
lowerBounds = -[repmat(optimizerSettings.translationBoundMm, 3, 1); repmat(rotationBoundRad, 3, 1)];
upperBounds = -lowerBounds;
sigma       = [repmat(optimizerSettings.translationSigmaMm, 3, 1); repmat(rotationSigmaRad, 3, 1)];

%% PREPARE THE RUN FOLDER

% The external CMA-ES code loads and saves a progress file at a fixed path
% below the current folder, so the file is created first and the search
% runs from inside the run folder. The original folder is restored when
% this function ends, also after an error.
progressFolder = fullfile(runFolder, 'functions', 'optimizers', 'CMAES', 'OptData');
mkdir(progressFolder);
val_list = []; %#ok<NASGU>
i_opts   = 1;  %#ok<NASGU>
save(fullfile(progressFolder, 'OptSaver.mat'), 'val_list', 'i_opts');

originalFolder = pwd;
restoreFolder  = onCleanup(@() cd(originalFolder));
cd(runFolder);

%% SET THE CMA-ES OPTIONS AS THE FRAMEWORK DOES

% The same options as buildCMAESOptions in runBonePoseOptimization: one
% pose per cost call, parallel candidates, no restarts, logs in the run
% folder and no live plots.
opts = cmaes_parfor('defaults');
opts.LBounds           = lowerBounds;
opts.UBounds           = upperBounds;
opts.PopSize           = optimizerSettings.populationSize;
opts.MaxFunEvals       = optimizerSettings.maxFunctionEvaluations;
opts.Restarts          = 0;
opts.EvalParallel      = 'no';
opts.ParforRun         = 1;
opts.ParforWorkers     = optimizerSettings.parforWorkers;
opts.SaveVariables     = 'final';
opts.SaveFilename      = 'variablescmaes.mat';
opts.LogFilenamePrefix = 'outcmaes';
opts.LogModulo         = 1;
opts.LogPlot           = 'off';
opts.DispModulo        = 1;
opts.Seed              = optimizerSettings.seed;

%% RUN THE SEARCH FROM THE START POSE

% Pose vector zero is data.T_CT_ref_initial, the coarse start pose. CMA-ES
% passes data and config on to every cost call.
[xmin, fmin, counteval, stopflag, ~, bestever] = cmaes_parfor( ...
    costFunctionName, zeros(6, 1), sigma, opts, data, config);

% The best pose seen in the whole run is the result, as in the framework;
% the final generation's best is only a fallback.
if isstruct(bestever) && isfield(bestever, 'x')
    bestPoseVector = bestever.x(:);
    bestCost       = bestever.f;
else
    bestPoseVector = xmin(:);
    bestCost       = fmin;
end

result.bestPoseVector      = bestPoseVector;
result.bestCost            = bestCost;
result.T_CT_ref_best       = stateVectorToTMatrix(bestPoseVector, data.T_CT_ref_initial, data.pivotPointRef);
result.functionEvaluations = counteval;
result.stopFlag            = stopflag;
result.runFolder           = runFolder;
end
