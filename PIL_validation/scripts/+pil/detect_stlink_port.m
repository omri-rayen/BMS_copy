function port = detect_stlink_port()
% Returns the COM port name of the ST-Link Virtual COM Port.
% Falls back to the first available serial port if ST-Link is not found.
ports = serialportlist("available");
if isempty(ports)
    error('pil:detect_stlink_port:none', 'No serial ports available.');
end

% Try to identify the ST-Link VCP via Windows PnP info.
[ok, out] = system('powershell -NoProfile -Command "Get-PnpDevice -Class Ports -Status OK | Where-Object { $_.FriendlyName -match ''STLink'' } | Select-Object -ExpandProperty FriendlyName"');
if ok == 0 && contains(out, 'COM')
    tok = regexp(out, 'COM\d+', 'match', 'once');
    if ~isempty(tok) && any(ports == tok)
        port = tok;
        return
    end
end

port = char(ports(1));
warning('pil:detect_stlink_port:fallback', ...
    'ST-Link VCP not detected; using first available port %s.', port);
end
