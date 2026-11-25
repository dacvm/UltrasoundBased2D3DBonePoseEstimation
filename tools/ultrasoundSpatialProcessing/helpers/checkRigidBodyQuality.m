function rowQuality = checkRigidBodyQuality(rigidBodyRow, bodyNames, qualityRule)
%CHECKRIGIDBODYQUALITY Check the QTM residuals of one CSV row against fixed limits.
% QTM reports two kinds of residual for every rigid body:
% - a marker residual per marker: how well the cameras agree on where that
%   one marker is. A large value means camera disagreement (noise, a partial
%   reflection), not necessarily a wrong position;
% - a body residual: how well QTM's stored template fits the measured
%   markers of that body.
% This function compares both with the limits from the config and writes a
% readable reason for every problem it finds. It only labels the row; it never
% removes data. Combining several bodies or rows into the label of one result
% is done afterwards by combineRowQuality.
%
% Inputs:
%   rigidBodyRow - One-row table from readCSV_qualisysRigidBodiesV02. Every
%                  body column holds a 1x1 cell with the body record
%                  (fields residual, markerLabels, markers, markerResiduals).
%   bodyNames    - 1xB cell of body names to check, for example
%                  {'B_N_REF', 'B_N_PRB', 'C_F_PRO', 'C_T_DIS'}.
%   qualityRule  - Struct with the limits in mm:
%                    maxMarkerResidualMm - largest allowed marker residual;
%                    maxBodyResidualMm   - largest allowed body residual.
%
% Output:
%   rowQuality - 1xB struct array, one element per body, with fields:
%                  bodyName - name of the checked body;
%                  passed   - true when the body has no problem;
%                  reasons  - 1xI string array of readable problem texts,
%                             e.g. "C_F_PRO_4 marker residual 1.21 mm > 1.00 mm";
%                  issues   - 1xI struct array with the same problems in a
%                             form that can be counted over many rows:
%                               source  - body or marker label, e.g. "C_F_PRO_4";
%                               kind    - "markerResidual", "bodyResidual"
%                                         or "missing";
%                               valueMm - the residual (NaN when missing);
%                               limitMm - the limit it was compared with;
%                               reason  - the readable text.
%                A value exactly at a limit passes; only larger values fail.
%                A missing value fails, because the cameras did not see it.

emptyIssues = struct('source', {}, 'kind', {}, 'valueMm', {}, 'limitMm', {}, 'reason', {});
rowQuality  = struct('bodyName', {}, 'passed', {}, 'reasons', {}, 'issues', {});

for bodyIndex = 1:numel(bodyNames)
    bodyName   = bodyNames{bodyIndex};
    bodyRecord = rigidBodyRow.(bodyName){1};
    issues     = emptyIssues;

    % Body residual: NaN means QTM did not fit the body in this row (or an
    % older CSV has no residual column). Either way the row can't be trusted.
    bodyLimit = qualityRule.maxBodyResidualMm;
    if isnan(bodyRecord.residual)
        issues(end + 1) = makeIssue(bodyName, "missing", NaN, bodyLimit, ...
            sprintf('%s body residual not available (body not tracked)', bodyName)); %#ok<AGROW>
    elseif bodyRecord.residual > bodyLimit
        issues(end + 1) = makeIssue(bodyName, "bodyResidual", bodyRecord.residual, bodyLimit, ...
            sprintf('%s body residual %.2f mm > %.2f mm', bodyName, bodyRecord.residual, bodyLimit)); %#ok<AGROW>
    end

    % Marker residuals: check every labelled marker of this body. A marker
    % without a position or residual was not seen by the cameras.
    markerLimit = qualityRule.maxMarkerResidualMm;
    for markerIndex = 1:numel(bodyRecord.markerLabels)
        markerLabel    = bodyRecord.markerLabels{markerIndex};
        markerResidual = bodyRecord.markerResiduals(markerIndex);
        isMarkerTracked = all(isfinite(bodyRecord.markers(markerIndex, :))) && ~isnan(markerResidual);

        if ~isMarkerTracked
            issues(end + 1) = makeIssue(markerLabel, "missing", NaN, markerLimit, ...
                sprintf('%s marker not tracked', markerLabel)); %#ok<AGROW>
        elseif markerResidual > markerLimit
            issues(end + 1) = makeIssue(markerLabel, "markerResidual", markerResidual, markerLimit, ...
                sprintf('%s marker residual %.2f mm > %.2f mm', markerLabel, markerResidual, markerLimit)); %#ok<AGROW>
        end
    end

    % Starting from an empty 1x0 string keeps reasons a row of strings, also
    % when there are no issues at all.
    rowQuality(bodyIndex).bodyName = bodyName;
    rowQuality(bodyIndex).passed   = isempty(issues);
    rowQuality(bodyIndex).reasons  = [strings(1, 0), issues.reason];
    rowQuality(bodyIndex).issues   = issues;
end
end


function issue = makeIssue(source, kind, valueMm, limitMm, reasonText)
%MAKEISSUE Bundle one quality problem into a struct.
% Inputs: source (body or marker label), kind ("markerResidual",
% "bodyResidual" or "missing"), valueMm, limitMm, reasonText (readable text).
% Output: issue - scalar struct with the same fields as strings and numbers.

issue = struct( ...
    'source', string(source), ...
    'kind', kind, ...
    'valueMm', valueMm, ...
    'limitMm', limitMm, ...
    'reason', string(reasonText));
end
