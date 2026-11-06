#!/usr/bin/env python3
"""Read-only smoke check for Code Beige's running MCP server (no SDK or client package needed)."""
import argparse
import datetime
import json
import pathlib
import time
import urllib.error
import urllib.request


def check(endpoint, wait_seconds):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    request_id = 0

    def rpc(method, params=None, notification=False):
        nonlocal request_id
        request_id += 1
        message = {'jsonrpc': '2.0', 'method': method}
        if not notification:
            message['id'] = request_id
        if params is not None:
            message['params'] = params
        request = urllib.request.Request(endpoint, data=json.dumps(message).encode(), headers={
            'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream',
            'MCP-Protocol-Version': '2025-06-18',
        })
        with opener.open(request, timeout=10) as response:
            body = response.read()
            if notification:
                if response.status != 202:
                    raise RuntimeError('Notification was not accepted: HTTP ' + str(response.status))
                return None
        value = json.loads(body)
        if value.get('jsonrpc') != '2.0' or value.get('id') != request_id:
            raise RuntimeError('Response did not match the JSON-RPC request')
        if 'error' in value:
            raise RuntimeError(str(value['error']))
        return value['result']

    deadline = time.monotonic() + wait_seconds
    while True:
        try:
            initialized = rpc('initialize', {'protocolVersion': '2025-06-18', 'capabilities': {},
                                            'clientInfo': {'name': 'codebeige-smoke-check', 'version': '1.0'}})
            break
        except (OSError, urllib.error.URLError):
            if time.monotonic() >= deadline:
                raise
            time.sleep(0.5)
    if initialized.get('serverInfo', {}).get('name') != 'codebeige':
        raise RuntimeError('The endpoint is not the Code Beige MCP server')
    rpc('notifications/initialized', notification=True)
    rpc('ping')
    tools = rpc('tools/list')['tools']
    names = [tool['name'] for tool in tools]
    if len(names) != len(set(names)) or not {'codebeige_status', 'get_reference', 'get_project'}.issubset(names):
        raise RuntimeError('Missing or duplicate Code Beige tools')
    for tool in tools:
        if tool.get('inputSchema', {}).get('type') != 'object':
            raise RuntimeError('Invalid tool input schema: ' + tool['name'])

    def call(name):
        result = rpc('tools/call', {'name': name, 'arguments': {}})
        if result.get('isError') or not result.get('content'):
            raise RuntimeError(name + ' failed: ' + str(result))
        return '\n'.join(item.get('text', '') for item in result['content'])

    reference = call('get_reference')
    if not reference.strip():
        raise RuntimeError('Empty document reference')
    status = json.loads(call('codebeige_status'))
    project_read = False
    if status.get('projects'):
        project = json.loads(call('get_project'))
        if not {'appInfo', 'windows', 'menus'}.issubset(project):
            raise RuntimeError('Open document did not return the expected project model')
        project_read = True
    return {'status': 'passed', 'checkedAt': datetime.datetime.now(datetime.timezone.utc).isoformat(),
            'endpoint': endpoint, 'server': initialized['serverInfo'],
            'protocolVersion': initialized['protocolVersion'], 'toolCount': len(tools), 'tools': names,
            'checks': ['initialize', 'initialized notification', 'ping', 'tools/list', 'get_reference', 'codebeige_status']
                      + (['get_project'] if project_read else []),
            'openProjectCount': len(status.get('projects', [])), 'emulator': status.get('emulator')}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--endpoint', default='http://127.0.0.1:7341/mcp')
    parser.add_argument('--wait', type=float, default=30, help='Seconds to wait for app startup')
    parser.add_argument('--output', type=pathlib.Path)
    args = parser.parse_args()
    try:
        result = check(args.endpoint, args.wait)
    except Exception as error:
        result = {'status': 'failed', 'endpoint': args.endpoint, 'error': str(error)}
    content = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(content)
    print(content, end='')
    return 0 if result['status'] == 'passed' else 1


if __name__ == '__main__':
    raise SystemExit(main())
