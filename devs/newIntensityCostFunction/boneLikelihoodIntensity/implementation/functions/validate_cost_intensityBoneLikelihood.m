function [fixedParameters, hyperparameters] = validate_cost_intensityBoneLikelihood(fixedParameters, hyperparameters)
%VALIDATE_COST_INTENSITYBONELIKELIHOOD Validate the bone-likelihood cost settings.
% This function checks the fixed and sweepable parameters of the
% intensityBoneLikelihood cost model, so the shared config reader does not
% need to know what each model-specific setting means. Mistakes are reported
% when the config is read, before the slow preparation starts. It is
% written now, with the cost, so that registering the model in the move
% phase only needs one line in getBonePoseCostDefinition.
%
% Inputs:
%   fixedParameters - Struct with
%                       sampleSpacingMm     - distance between sample points
%                                             along the predicted lines (mm);
%                       boneEchoThicknessMm - h, the measured bone echo
%                                             thickness (mm);
%                       echoPeakPercentile  - percentile of the image
%                                             brightness used as the echo
%                                             peak level p, in (50, 100];
%                       belowWindowMinMm    - L_min, shortest usable window
%                                             of the nothing-below score (mm).
%   hyperparameters - Struct of candidate lists with
%                       belowGapMm   - g, gap below the pixel (mm, >= 0);
%                       belowWindowMm - L, window length (mm, > 0);
%                       reachSigmaMm - sigma_r, reach blur width (mm, >= 0;
%                                      0 = no reach step);
%                       incidenceWeightExponent - n, exponent of the
%                                      incidence weight c^n (>= 0; 0 = plain
%                                      mean).
%
% Outputs:
%   fixedParameters - Validated fixed settings stored as scalar doubles.
%   hyperparameters - Validated candidate arrays stored as row vectors.

% Require exactly the documented fields so JSON spelling mistakes fail early.
validateFieldNames(fixedParameters, ...
    {'sampleSpacingMm', 'boneEchoThicknessMm', 'echoPeakPercentile', 'belowWindowMinMm'}, ...
    'cost.fixedParameters');
validateFieldNames(hyperparameters, ...
    {'belowGapMm', 'belowWindowMm', 'reachSigmaMm', 'incidenceWeightExponent'}, ...
    'cost.hyperparameters');

% Lengths must be positive. The percentile must lie above the median,
% which is the background level b; otherwise p - b would be 0 or negative.
validateattributes(fixedParameters.sampleSpacingMm, {'numeric'}, ...
    {'scalar', 'real', 'positive', 'finite'}, mfilename, 'cost.fixedParameters.sampleSpacingMm');
validateattributes(fixedParameters.boneEchoThicknessMm, {'numeric'}, ...
    {'scalar', 'real', 'positive', 'finite'}, mfilename, 'cost.fixedParameters.boneEchoThicknessMm');
validateattributes(fixedParameters.echoPeakPercentile, {'numeric'}, ...
    {'scalar', 'real', '>', 50, '<=', 100}, mfilename, 'cost.fixedParameters.echoPeakPercentile');
validateattributes(fixedParameters.belowWindowMinMm, {'numeric'}, ...
    {'scalar', 'real', 'positive', 'finite'}, mfilename, 'cost.fixedParameters.belowWindowMinMm');

% A gap, a reach width and an exponent of 0 are allowed: all are useful
% baselines in a sweep (n = 0 reproduces the unweighted mean). A window
% must have a length.
validateCandidates(hyperparameters.belowGapMm,    'belowGapMm',    'nonnegative');
validateCandidates(hyperparameters.belowWindowMm, 'belowWindowMm', 'positive');
validateCandidates(hyperparameters.reachSigmaMm,  'reachSigmaMm',  'nonnegative');
validateCandidates(hyperparameters.incidenceWeightExponent, 'incidenceWeightExponent', 'nonnegative');

% A window shorter than L_min is never judged and gives S = 1, so with
% L_min above a candidate L the nothing-below score would be silently off
% for that whole run.
if fixedParameters.belowWindowMinMm > min(hyperparameters.belowWindowMm)
    error('validate_cost_intensityBoneLikelihood:WindowShorterThanMinimum', ...
          'cost.fixedParameters.belowWindowMinMm must not exceed the shortest cost.hyperparameters.belowWindowMm.');
end

% Rebuild both groups in one documented order. The generic planner uses
% this field order for stable table columns and combination numbers.
fixedParameters = struct( ...
    'sampleSpacingMm',     double(fixedParameters.sampleSpacingMm), ...
    'boneEchoThicknessMm', double(fixedParameters.boneEchoThicknessMm), ...
    'echoPeakPercentile',  double(fixedParameters.echoPeakPercentile), ...
    'belowWindowMinMm',    double(fixedParameters.belowWindowMinMm));
hyperparameters = struct( ...
    'belowGapMm',    double(hyperparameters.belowGapMm(:).'), ...
    'belowWindowMm', double(hyperparameters.belowWindowMm(:).'), ...
    'reachSigmaMm',  double(hyperparameters.reachSigmaMm(:).'), ...
    'incidenceWeightExponent', double(hyperparameters.incidenceWeightExponent(:).'));
end


%%

function validateCandidates(candidates, parameterName, signAttribute)
%VALIDATECANDIDATES Check one hyperparameter candidate list.
% candidates is the JSON list, parameterName its field name, and
% signAttribute 'positive' or 'nonnegative'. This helper has no output.

displayName = ['cost.hyperparameters.' parameterName];
validateattributes(candidates, {'numeric'}, ...
    {'vector', 'nonempty', 'real', 'finite', signAttribute}, mfilename, displayName);

% A repeated candidate would run the same combination twice.
if numel(unique(candidates)) ~= numel(candidates)
    error('validate_cost_intensityBoneLikelihood:DuplicateCandidate', ...
          '%s must not contain duplicate values.', displayName);
end
end


function validateFieldNames(sourceStruct, expectedNames, displayName)
%VALIDATEFIELDNAMES Require exactly the documented fields in one config group.
% sourceStruct is the JSON-derived parameter struct, expectedNames lists the
% accepted fields, and displayName identifies the group in error messages.

if ~isstruct(sourceStruct) || ~isscalar(sourceStruct)
    error('validate_cost_intensityBoneLikelihood:InvalidParameterGroup', ...
          '%s must be a JSON object.', displayName);
end

actualNames     = fieldnames(sourceStruct).';
missingNames    = setdiff(expectedNames, actualNames, 'stable');
unexpectedNames = setdiff(actualNames, expectedNames, 'stable');

if ~isempty(missingNames)
    error('validate_cost_intensityBoneLikelihood:MissingParameter', ...
          '%s is missing: %s.', displayName, strjoin(missingNames, ', '));
end

if ~isempty(unexpectedNames)
    error('validate_cost_intensityBoneLikelihood:UnexpectedParameter', ...
          '%s contains an unsupported field: %s.', displayName, strjoin(unexpectedNames, ', '));
end
end
