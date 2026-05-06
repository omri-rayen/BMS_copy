function s = signal(out, name)
% Pull a logged signal by name from sim output (yout dataset).
% Tries exact match first, then a fuzzy contains-match (case-insensitive)
% so naming variants (fault_flag vs fault_flags) don''t break tests. On
% failure, prints the available signal names.
yo  = out.yout;
val = exact_lookup(yo, name);
if isempty(val), val = block_lookup(yo, name); end
if isempty(val), val = fuzzy_lookup(yo, name); end
if isempty(val)
    error('mil:signal:notFound', ...
        'Signal "%s" not in sim output.\nAvailable: %s', name, strjoin(list_available(yo), ', '));
end
s.t = val.Time(:);
y   = squeeze(double(val.Data));
if isvector(y), y = y(:); end
if size(y,1) ~= numel(s.t) && size(y,2) == numel(s.t), y = y.'; end
s.y = y;
end

function val = exact_lookup(yo, name)
val = [];
for i = 1:yo.numElements
    el = yo.getElement(i);
    if strcmp(el.Name, name), val = el.Values; return, end
    v = el.Values;
    if isstruct(v) && isfield(v, name), val = v.(name); return, end
    if isobject(v)
        try, val = v.(name); return, catch, end
    end
end
end

function val = block_lookup(yo, name)
% Match by source Outport block name (covers unlabeled signal lines).
val = [];
for i = 1:yo.numElements
    el = yo.getElement(i);
    try
        bp   = el.BlockPath;
        last = bp.getBlock(bp.getLength);   % e.g. 'bms_master/prob_3'
        parts = strsplit(char(last), '/');
        if strcmp(parts{end}, name), val = el.Values; return, end
    catch
    end
end
end

function val = fuzzy_lookup(yo, name)
val = []; needle = lower(name);
for i = 1:yo.numElements
    el = yo.getElement(i);
    n = lower(el.Name);
    if ~isempty(n) && (contains(n, needle) || contains(needle, n))
        val = el.Values; return
    end
    v = el.Values;
    if isstruct(v)
        fns = fieldnames(v);
        for j = 1:numel(fns)
            fn = lower(fns{j});
            if contains(fn, needle) || contains(needle, fn)
                val = v.(fns{j}); return
            end
        end
    end
end
end

function avail = list_available(yo)
avail = strings(0,1);
for i = 1:yo.numElements
    el = yo.getElement(i);
    avail(end+1,1) = string(el.Name);
    v = el.Values;
    if isstruct(v)
        fns = fieldnames(v);
        for j = 1:numel(fns), avail(end+1,1) = string(fns{j}); end
    end
end
end
