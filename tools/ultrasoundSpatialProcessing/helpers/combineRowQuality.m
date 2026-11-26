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

% Go through the rows one by one and keep only the problems of the bodies this
% result depends on. Problems of every other body are dropped here, which is
% what keeps a femur marker from flagging a tibia record.
rowsChecked = numel(rowQualities);
issuesPerRow = cell(1, rowsChecked);
for rowIndex = 1:rowsChecked
    bodyResults  = rowQualities{rowIndex};
    isRelevant   = ismember({bodyResults.bodyName}, bodyNames);
    issuesPerRow{rowIndex} = [bodyResults(isRelevant).issues];
end

% A row counts as flagged once, however many problems it has, so the count
% says how many rows behind this result are less certain.
rowsFlagged = sum(~cellfun(@isempty, issuesPerRow));
allIssues   = [issuesPerRow{:}];

% With only the relevant problems left, the reasons can be written. One row
% already has exact texts with its own values, so they are reused as they are.
if rowsChecked == 1
    reasons = [strings(1, 0), allIssues.reason];

% Many rows have different values, so listing every text would repeat the same
% problem dozens of times. Instead each problem (same marker or body, same
% kind) is written once, with how many rows had it.
else
    % Start with no reasons. If no row had a problem, this empty list is the
    % final answer and the grouping below is skipped.
    reasons = strings(1, 0);
    if ~isempty(allIssues)
        % Give every problem a name that says WHAT went wrong but not by how
        % much: its source plus its kind, e.g. "C_F_PRO_4 markerResidual".
        % The measured value is left out on purpose, because it differs from
        % row to row; without it, the same problem in 44 rows gets the same
        % name 44 times, and that shared name is what lets us group them.
        problemKeys = [allIssues.source] + " " + [allIssues.kind];

        % unique turns the 44 copies into one entry per different problem.
        % 'stable' keeps the order in which problems first appear, so the
        % reasons come out in a predictable order (bodies and markers as
        % checked) instead of alphabetically. firstIndices points at the first
        % issue with each name; that one is used as the example of the problem.
        [uniqueKeys, firstIndices] = unique(problemKeys, 'stable');

        % Now write one reason per different problem. For each name, collect
        % all issues that carry it: their number is how many rows had the
        % problem, and their values give the worst case. summarizeRepeatedIssue
        % turns that into one text, e.g. "C_F_PRO_4 marker residual > 1.00 mm
        % in 44 of 44 rows (max 1.32 mm)".
        for keyIndex = 1:numel(uniqueKeys)
            matchingIssues = allIssues(problemKeys == uniqueKeys(keyIndex));
            firstIssue     = allIssues(firstIndices(keyIndex));
            reasons(end + 1) = summarizeRepeatedIssue( ...
                firstIssue, matchingIssues, rowsChecked); %#ok<AGROW>
        end
    end
end

% Finally, the four parts form one label with the same shape for every
% plane, pose and intersection, so later code can read them all the same way.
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

% Each matching issue comes from a different row, so their number is the
% number of rows that had this problem.
rowCount = numel(matchingIssues);

% A residual problem is summarized by its limit and its worst value, which
% shows how far the rows went over. A missing value has no number, so its
% single-row text, which already names what was missing, gets only the count.
switch firstIssue.kind
    case "markerResidual"
        reasonText = sprintf('%s marker residual > %.2f mm in %d of %d rows (max %.2f mm)', ...
            firstIssue.source, firstIssue.limitMm, rowCount, rowsChecked, max([matchingIssues.valueMm]));
    case "bodyResidual"
        reasonText = sprintf('%s body residual > %.2f mm in %d of %d rows (max %.2f mm)', ...
            firstIssue.source, firstIssue.limitMm, rowCount, rowsChecked, max([matchingIssues.valueMm]));
    case "missing"
        reasonText = sprintf('%s in %d of %d rows', firstIssue.reason, rowCount, rowsChecked);
end

% The text is returned as a string, so it fits into the reasons array.
reasonText = string(reasonText);
end
