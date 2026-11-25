function quality = combineRowQuality(rowQualities, bodyNames)
%COMBINEROWQUALITY Build the quality label of one result from its CSV rows.
% Each result of the pipeline (an image plane, a bone pose, an intersection)
% depends on only some rigid bodies, and on one or more CSV rows. Its label
% should only reflect those. For example, a tibia intersection must not be
% flagged because a femur marker is noisy. This function keeps the problems
% of the given bodies only, counts how many rows had a problem, and writes the
% reasons. Planes, intersections and averaged poses all use this one function,
% so their labels always look the same.
%
% Inputs:
%   rowQualities - 1xR cell. Cell r holds the struct array that
%                  checkRigidBodyQuality returned for one CSV row.
%   bodyNames    - Cell of the body names this result depends on, for example
%                  {'B_N_REF', 'B_N_PRB', 'C_F_PRO'} for a femur intersection.
%
% Output:
%   quality - Scalar struct with fields:
%               passed      - true when no row behind this result was flagged;
%               reasons     - 1xI string array, empty when passed. For one row
%                             these are the texts of checkRigidBodyQuality.
%                             For many rows, each kind of problem is listed
%                             once with its count, e.g. "C_F_PRO_4 marker
%                             residual > 1.00 mm in 44 of 44 rows (max 1.32 mm)";
%               rowsChecked - number of CSV rows this result is built from;
%               rowsFlagged - how many of those rows had at least one problem.

% Collect the problems of the relevant bodies, row by row.
rowsChecked = numel(rowQualities);
issuesPerRow = cell(1, rowsChecked);
for rowIndex = 1:rowsChecked
    bodyResults  = rowQualities{rowIndex};
    isRelevant   = ismember({bodyResults.bodyName}, bodyNames);
    issuesPerRow{rowIndex} = [bodyResults(isRelevant).issues];
end
rowsFlagged = sum(~cellfun(@isempty, issuesPerRow));
allIssues   = [issuesPerRow{:}];

if rowsChecked == 1
    % One row: its own texts already say everything, with the exact values.
    reasons = [strings(1, 0), allIssues.reason];
else
    % Many rows: the exact values differ per row, so list each problem
    % (same marker or body, same kind) once, with how often it happened.
    reasons = strings(1, 0);
    if ~isempty(allIssues)
        problemKeys = [allIssues.source] + " " + [allIssues.kind];
        [uniqueKeys, firstIndices] = unique(problemKeys, 'stable');
        for keyIndex = 1:numel(uniqueKeys)
            matchingIssues = allIssues(problemKeys == uniqueKeys(keyIndex));
            firstIssue     = allIssues(firstIndices(keyIndex));
            reasons(end + 1) = summarizeRepeatedIssue( ...
                firstIssue, matchingIssues, rowsChecked); %#ok<AGROW>
        end
    end
end

quality = struct( ...
    'passed', rowsFlagged == 0, ...
    'reasons', reasons, ...
    'rowsChecked', rowsChecked, ...
    'rowsFlagged', rowsFlagged);
end


function reasonText = summarizeRepeatedIssue(firstIssue, matchingIssues, rowsChecked)
%SUMMARIZEREPEATEDISSUE Write one text for the same problem seen in several rows.
% Inputs: firstIssue (one example of the problem), matchingIssues (all issues
% of that problem, at most one per row), rowsChecked (total number of rows).
% Output: reasonText - string such as
% "C_F_PRO_4 marker residual > 1.00 mm in 44 of 44 rows (max 1.32 mm)".

rowCount = numel(matchingIssues);
switch firstIssue.kind
    case "markerResidual"
        reasonText = sprintf('%s marker residual > %.2f mm in %d of %d rows (max %.2f mm)', ...
            firstIssue.source, firstIssue.limitMm, rowCount, rowsChecked, max([matchingIssues.valueMm]));
    case "bodyResidual"
        reasonText = sprintf('%s body residual > %.2f mm in %d of %d rows (max %.2f mm)', ...
            firstIssue.source, firstIssue.limitMm, rowCount, rowsChecked, max([matchingIssues.valueMm]));
    case "missing"
        % The single-row text already names what was missing.
        reasonText = sprintf('%s in %d of %d rows', firstIssue.reason, rowCount, rowsChecked);
end
reasonText = string(reasonText);
end
