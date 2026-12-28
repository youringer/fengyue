# -*- coding: utf-8 -*-
import urllib.request, urllib.parse, json, base64
B = 'http://127.0.0.1:8091'
PNG = base64.b64encode(base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='
)).decode()
def post(p, **kw):
    req = urllib.request.Request(B + p, data=urllib.parse.urlencode(kw).encode(), method='POST')
    with urllib.request.urlopen(req, timeout=20) as r: return r.read().decode('utf-8', 'replace')
def get(p):
    with urllib.request.urlopen(B + p, timeout=20) as r: return r.read().decode('utf-8', 'replace')
def ev(**kw):
    req = urllib.request.Request(B + '/api/fengxin/bot_event',
        data=json.dumps(kw, ensure_ascii=False).encode(),
        headers={'Content-Type': 'application/json'}, method='POST')
    with urllib.request.urlopen(req, timeout=20) as r: return r.read().decode('utf-8', 'replace')

print('REG1', post('/api/fengxin/account_register', user='u1', password='p1', qq='3870092769')[:100])
print('REG2', post('/api/fengxin/account_register', user='u2', password='p2', qq='99999999')[:100])
g = json.loads(post('/api/fengxin/app_group_create', user='u1', password='p1', name='测试内群'))
print('CREATE', g)
code = g['group']['group_code']
print('JOIN', post('/api/fengxin/app_group_join', user='u2', password='p2', code=code)[:150])
print('GSEND', post('/api/fengxin/app_group_send', user='u1', password='p1', code=code,
                    text='群内第一句', image_b64=PNG)[:220])
print('GMSGS', get('/api/fengxin/app_group_messages?code=' + code + '&since=0')[:350])
print('GLIST', get('/api/fengxin/app_groups?user=u1')[:220])

print('ADD_FRIEND_CMD', ev(message_type='private', user_id='3870092769', text='加好友 3870092769')[:220])
print('DM_SEND', post('/api/fengxin/qq_dm_send', user='u1', password='p1', peer_qq='3870092769',
                      text='你好好友', image_b64=PNG)[:250])
print('DM_INBOUND', ev(message_type='private', user_id='3870092769', sender_name='YouRing',
                       text='好友回复了', image='')[200:])
print('DM_MSGS', get('/api/fengxin/qq_dm?user=u1&peer_qq=3870092769&since=0')[:400])
print('FRIENDS', get('/api/fengxin/qq_friends?user=u1')[:220])
