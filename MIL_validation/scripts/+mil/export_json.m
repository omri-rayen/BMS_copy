function export_json(report, file)
% Pretty-print a struct to JSON. Wraps jsonencode so we get one entry point.
[d,~,~] = fileparts(file);
if ~isempty(d) && ~isfolder(d), mkdir(d); end
fid = fopen(file, 'w');
if fid < 0, error('mil.export_json: cannot open %s', file); end
c = onCleanup(@() fclose(fid));
fwrite(fid, jsonencode(report, 'PrettyPrint', true));
end
