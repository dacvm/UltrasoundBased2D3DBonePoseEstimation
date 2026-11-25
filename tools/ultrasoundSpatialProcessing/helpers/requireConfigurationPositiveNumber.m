function numberValue = requireConfigurationPositiveNumber(parentObject, fieldName, fieldLabel)
%REQUIRECONFIGURATIONPOSITIVENUMBER Return one required positive JSON number.
% Quality limits such as a maximum residual must be written in the config
% itself. This helper stops with a clear message when a limit is missing,
% is not a number, or is zero, negative or infinite, instead of silently
% falling back to a hidden default.
%
% Inputs:
%   parentObject - Scalar MATLAB struct decoded from a JSON object.
%   fieldName    - Field name to read from parentObject.
%   fieldLabel   - User-facing field path included in error messages.
%
% Output:
%   numberValue - The positive, finite double stored in the named field.

% Report a missing value before trying to inspect its type.
if ~isfield(parentObject, fieldName)
    error('build_ultrasoundBone_intersectionData:MissingConfigurationField', ...
        'Required configuration field "%s" is missing.', fieldLabel);
end
numberValue = parentObject.(fieldName);

% One real number above zero is the only meaningful limit.
if ~isnumeric(numberValue) || ~isscalar(numberValue) ...
        || ~isfinite(numberValue) || numberValue <= 0
    error('build_ultrasoundBone_intersectionData:InvalidConfigurationField', ...
        'Configuration field "%s" must be one positive, finite number.', ...
        fieldLabel);
end
numberValue = double(numberValue);
end
