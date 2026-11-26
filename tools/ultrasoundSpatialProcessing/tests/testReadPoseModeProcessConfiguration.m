function tests = testReadPoseModeProcessConfiguration
%TESTREADPOSEMODEPROCESSCONFIGURATION Test the qualityRule part of the config.
% The QTM quality limits must come from the config, with no hidden default,
% so a run can never use limits nobody wrote down. These tests start from
% the tracked template, point its input paths at small placeholder files in
% a temporary folder (the reader only checks that they exist), and then
% change or remove a limit.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase)
%SETUPONCE Put the helpers on the path and read the template once.
% testCase stores the template path for the tests. This function has no output.

testFilePath = mfilename('fullpath');
toolRoot = fileparts(fileparts(testFilePath));
addpath(fullfile(toolRoot, 'helpers'));
testCase.TestData.templatePath = fullfile(toolRoot, 'configs', ...
    'ultrasoundBone_intersectionData_poseModesConfig.json');
end


function setup(testCase)
%SETUP Make a temporary folder with placeholder input files.
% testCase stores the folder and the decoded template. No output.

temporaryFolder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
folderPath = temporaryFolder.Folder;
fclose(fopen(fullfile(folderPath, 'fcal.xml'), 'w'));
fclose(fopen(fullfile(folderPath, 'ct.mat'), 'w'));

rawConfiguration = jsondecode(fileread(testCase.TestData.templatePath));
rawConfiguration.input.acquisitionDirectory = folderPath;
rawConfiguration.input.fcalConfigFilePath = folderPath;
rawConfiguration.input.fcalConfigFileName = 'fcal.xml';
rawConfiguration.input.ctPostProcessedMatFilePath = folderPath;
rawConfiguration.input.ctPostProcessedMatFileName = 'ct.mat';
rawConfiguration.output.ultrasoundIntersectionOutputPath = folderPath;

testCase.TestData.folderPath = folderPath;
testCase.TestData.rawConfiguration = rawConfiguration;
end


function testTemplateLimitsAreRead(testCase)
%TESTTEMPLATELIMITSAREREAD The template holds the agreed limits and the probe is checked.
% testCase supplies verification methods. This function has no output.

configuration = readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, testCase.TestData.rawConfiguration));

testCase.verifyEqual(configuration.qualityRule.maxMarkerResidualMm, 1.0);
testCase.verifyEqual(configuration.qualityRule.maxBodyResidualMm, 0.8);
testCase.verifyTrue(ismember('B_N_PRB', configuration.requiredRigidBodyNames));
end


function testMissingLimitStops(testCase)
%TESTMISSINGLIMITSTOPS A missing limit is an error, not a silent default.
% testCase supplies verification methods. This function has no output.

rawConfiguration = testCase.TestData.rawConfiguration;
rawConfiguration.qualityRule = rmfield(rawConfiguration.qualityRule, 'maxBodyResidualMm');

testCase.verifyError(@() readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, rawConfiguration)), ...
    'build_ultrasoundBone_intersectionData:MissingConfigurationField');
end


function testMissingSectionStops(testCase)
%TESTMISSINGSECTIONSTOPS A config without the qualityRule section is an error.
% testCase supplies verification methods. This function has no output.

rawConfiguration = rmfield(testCase.TestData.rawConfiguration, 'qualityRule');

testCase.verifyError(@() readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, rawConfiguration)), ...
    'build_ultrasoundBone_intersectionData:MissingConfigurationField');
end


function testNegativeLimitStops(testCase)
%TESTNEGATIVELIMITSTOPS A limit at or below zero is meaningless and rejected.
% testCase supplies verification methods. This function has no output.

rawConfiguration = testCase.TestData.rawConfiguration;
rawConfiguration.qualityRule.maxMarkerResidualMm = -1;

testCase.verifyError(@() readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, rawConfiguration)), ...
    'build_ultrasoundBone_intersectionData:InvalidConfigurationField');
end


function testTemplateConfidenceIsRead(testCase)
%TESTTEMPLATECONFIDENCEISREAD The template holds the agreed 95 % band confidence.
% testCase supplies verification methods. This function has no output.

configuration = readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, testCase.TestData.rawConfiguration));

testCase.verifyEqual(configuration.uncertaintyBand.confidence, 0.95);
end


function testMissingConfidenceStops(testCase)
%TESTMISSINGCONFIDENCESTOPS A config without the band confidence is an error.
% testCase supplies verification methods. This function has no output.

rawConfiguration = rmfield(testCase.TestData.rawConfiguration, 'uncertaintyBand');

testCase.verifyError(@() readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, rawConfiguration)), ...
    'build_ultrasoundBone_intersectionData:MissingConfigurationField');
end


function testConfidenceOfOneOrMoreStops(testCase)
%TESTCONFIDENCEOFONEORMORESTOPS A confidence of 1 (or 95 instead of 0.95) is rejected.
% A 100 % band would be infinitely wide, and 95 is a likely typo for 0.95.
% testCase supplies verification methods. This function has no output.

rawConfiguration = testCase.TestData.rawConfiguration;
rawConfiguration.uncertaintyBand.confidence = 95;

testCase.verifyError(@() readPoseModeProcessConfiguration( ...
    writeConfiguration(testCase, rawConfiguration)), ...
    'build_ultrasoundBone_intersectionData:InvalidConfigurationField');
end


function configurationPath = writeConfiguration(testCase, rawConfiguration)
%WRITECONFIGURATION Save a config struct as JSON in the temporary folder.
% Inputs: testCase (holds the folder), rawConfiguration (struct to save).
% Output: configurationPath - full path of the written JSON file.

configurationPath = fullfile(testCase.TestData.folderPath, 'config.json');
fileId = fopen(configurationPath, 'w');
fprintf(fileId, '%s', jsonencode(rawConfiguration));
fclose(fileId);
end
