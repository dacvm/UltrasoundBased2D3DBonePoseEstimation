function configuration = readPoseModeProcessConfiguration(configurationPath)
%READPOSEMODEPROCESSCONFIGURATION Read static/kinematic preparation settings.
% This function validates the input and output sections plus the top-level
% pose settings, then returns resolved paths and normalized mode values.
%
% Input:
%   configurationPath - Path to the JSON configuration file.
%
% Output:
%   configuration - Scalar struct containing nested input and output sections,
%                   selected pins, the QTM quality limits (qualityRule), the
%                   uncertainty band confidence (uncertaintyBand), and
%                   normalized or derived mode settings.

% Report a missing file separately from malformed JSON so the user knows
% whether to correct the path or the contents.
if ~isfile(configurationPath)
    error('build_ultrasoundBone_intersectionData_poseModes:ConfigurationNotFound', 'Configuration file not found: %s', configurationPath);
end

% Include the source path when the JSON cannot be parsed.
try
    rawConfiguration = jsondecode(fileread(configurationPath));
catch configurationError
    error('build_ultrasoundBone_intersectionData_poseModes:InvalidConfigurationJson', 'Could not read configuration JSON "%s". Reason: %s', configurationPath, configurationError.message);
end

% The rest of the reader expects one object with named sections.
if ~isstruct(rawConfiguration) || ~isscalar(rawConfiguration)
    error('build_ultrasoundBone_intersectionData_poseModes:InvalidConfigurationRoot', 'Configuration JSON must contain one object at its top level.');
end

% Relative paths in the JSON are resolved beside the JSON file itself.
configurationDirectory = fileparts(configurationPath);

% Require the two grouped sections before reading their child fields. The pin
% selection and pose mode remain at the top level to keep the JSON concise.
rawInput  = requireConfigurationObject(rawConfiguration, 'input',  'input');
rawOutput = requireConfigurationObject(rawConfiguration, 'output', 'output');

% Resolve the acquisition folder relative to the JSON file when needed.
% The last two arguments say what must exist: a directory (no extension).
acquisitionDirectorySetting = requireConfigurationText(rawInput, 'acquisitionDirectory', 'input.acquisitionDirectory');
configuration.input.acquisitionDirectory = resolveConfiguredInputPath(acquisitionDirectorySetting, configurationDirectory, 'input.acquisitionDirectory', 'directory', '');

% Join each separately configured directory and filename before validation.
% Store the canonical directory and filename separately so the returned
% configuration continues to mirror the JSON structure.
fcalFilePathSetting = requireConfigurationText(rawInput, 'fcalConfigFilePath', 'input.fcalConfigFilePath');
fcalFileNameSetting = requireConfigurationText(rawInput, 'fcalConfigFileName', 'input.fcalConfigFileName');
fcalFileSetting     = fullfile(fcalFilePathSetting, fcalFileNameSetting);
resolvedFcalFile    = resolveConfiguredInputPath(fcalFileSetting, configurationDirectory, 'input.fcalConfigFilePath/input.fcalConfigFileName', 'file', '.xml');

[fcalDirectory, fcalBaseName, fcalExtension] = fileparts(resolvedFcalFile);
configuration.input.fcalConfigFilePath = fcalDirectory;
configuration.input.fcalConfigFileName = [fcalBaseName fcalExtension];

ctFilePathSetting = requireConfigurationText(rawInput, 'ctPostProcessedMatFilePath', 'input.ctPostProcessedMatFilePath');
ctFileNameSetting = requireConfigurationText(rawInput, 'ctPostProcessedMatFileName', 'input.ctPostProcessedMatFileName');
ctFileSetting     = fullfile(ctFilePathSetting, ctFileNameSetting);
resolvedCtFile    = resolveConfiguredInputPath(ctFileSetting, configurationDirectory, 'input.ctPostProcessedMatFilePath/input.ctPostProcessedMatFileName', 'file', '.mat');

[ctDirectory, ctBaseName, ctExtension] = fileparts(resolvedCtFile);
configuration.input.ctPostProcessedMatFilePath = ctDirectory;
configuration.input.ctPostProcessedMatFileName = [ctBaseName ctExtension];

% The export browser needs an existing directory for its initial location.
outputPathSetting = requireConfigurationText(rawOutput, 'ultrasoundIntersectionOutputPath', 'output.ultrasoundIntersectionOutputPath');
configuration.output.ultrasoundIntersectionOutputPath = resolveConfiguredInputPath(outputPathSetting, configurationDirectory, 'output.ultrasoundIntersectionOutputPath', 'directory', '');

% Normalize the selected pin places before building their Qualisys names.
rawPinSelection = requireConfigurationObject(rawConfiguration, 'pinSelection', 'pinSelection');

femurPinSetting = requireConfigurationText(rawPinSelection, 'F', 'pinSelection.F');
femurPinPlace   = normalizePinPlace(femurPinSetting, 'F', 'pinSelection.F');
tibiaPinSetting = requireConfigurationText(rawPinSelection, 'T', 'pinSelection.T');
tibiaPinPlace   = normalizePinPlace(tibiaPinSetting, 'T', 'pinSelection.T');

configuration.pinSelection = struct();
configuration.pinSelection.F = femurPinPlace;
configuration.pinSelection.T = tibiaPinPlace;

% One mode is enough to describe the acquisition policy: perDataRow means
% kinematic, while the three reducing modes describe static snapshots.
% The mode is compared in lower case, so the JSON may use any capitalization.
requestedMode = lower(requireConfigurationText(rawConfiguration, 'bonePoseMode', 'bonePoseMode'));
validModes = {'average', 'first', 'last', 'perdatarow'};
if ~ismember(requestedMode, validModes)
    error('build_ultrasoundBone_intersectionData_poseModes:InvalidBonePoseMode', 'bonePoseMode must be "average", "first", "last", or "perDataRow".');
end

if strcmp(requestedMode, 'perdatarow')
    configuration.bonePoseMode   = "perDataRow";
    configuration.processingMode = "kinematic";
else
    configuration.bonePoseMode   = string(requestedMode);
    configuration.processingMode = "static";
end

% The QTM quality rule flags CSV rows whose marker or body residuals are too
% large. Both limits must be written in the config, so they are fixed before
% anyone looks at the results and are the same for every dataset.
rawQualityRule = requireConfigurationObject(rawConfiguration, 'qualityRule', 'qualityRule');

maxMarkerResidualMm = requireConfigurationPositiveNumber(rawQualityRule, 'maxMarkerResidualMm', 'qualityRule.maxMarkerResidualMm');
maxBodyResidualMm   = requireConfigurationPositiveNumber(rawQualityRule, 'maxBodyResidualMm',   'qualityRule.maxBodyResidualMm');

configuration.qualityRule = struct();
configuration.qualityRule.maxMarkerResidualMm = maxMarkerResidualMm;
configuration.qualityRule.maxBodyResidualMm   = maxBodyResidualMm;

% The uncertainty band around each intersection line covers the bone-pose
% uncertainty with this confidence. Like the quality limits, it must be
% written in the config so it is fixed before anyone looks at the results.
% A confidence is a fraction, so it must lie strictly between 0 and 1.
rawUncertaintyBand = requireConfigurationObject(rawConfiguration, 'uncertaintyBand', 'uncertaintyBand');
bandConfidence = requireConfigurationPositiveNumber(rawUncertaintyBand, 'confidence', 'uncertaintyBand.confidence');
if bandConfidence >= 1
    error('build_ultrasoundBone_intersectionData:InvalidConfigurationField', 'Configuration field "uncertaintyBand.confidence" must lie between 0 and 1, for example 0.95.');
end

configuration.uncertaintyBand = struct();
configuration.uncertaintyBand.confidence = bandConfidence;

% Every CSV must contain the bodies the pipeline uses: the reference, the
% probe and the selected pin of each bone. The same list is the set of bodies
% whose residuals the quality rule checks. The probe is listed because the
% image plane depends on it, even though its pose comes from the MHA file.
femurPinBodyName = sprintf('C_F_%s', configuration.pinSelection.F);
tibiaPinBodyName = sprintf('C_T_%s', configuration.pinSelection.T);
configuration.requiredRigidBodyNames = {'B_N_REF', 'B_N_PRB', femurPinBodyName, tibiaPinBodyName};
end
