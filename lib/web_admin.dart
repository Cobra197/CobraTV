import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';

class WebAdminServer {
  HttpServer? _server;
  Map<String, dynamic> Function()? _getState;
  Future<void> Function(Map<String, String>)? _onAction;

  Future<String?> start({
    required Map<String, dynamic> Function() getState,
    required Future<void> Function(Map<String, String>) onAction,
    int port = 8080,
  }) async {
    _getState = getState;
    _onAction = onAction;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } catch (e) {
      debugPrint('WebAdmin bind fail: $e');
      return null;
    }
    _server!.listen(_handle);
    return await _localIp();
  }

  void stop() {
    _server?.close(force: true);
    _server = null;
  }

  Future<String?> _localIp() async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final i in ifaces) {
        for (final a in i.addresses) {
          if (!a.isLoopback) return a.address;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.method == 'POST' && req.uri.path == '/action') {
        final data = await utf8.decoder.bind(req).join();
        final form = Uri.splitQueryString(data);
        if (_onAction != null) await _onAction!(form);
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': true}));
      } else {
        req.response.headers.contentType = ContentType.html;
        req.response.write(_html());
      }
    } catch (e) {
      req.response.statusCode = 500;
      req.response.write('error: $e');
    }
    await req.response.close();
  }

  String _html() {
    final state = _getState != null ? _getState!() : <String, dynamic>{};
    final json = jsonEncode(state).replaceAll('</', '<\\/');
    return '''<!doctype html><html><head><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1">
<title>CobraTV Web Admin</title>
<style>
body{font-family:sans-serif;background:#0B1120;color:#fff;margin:0;padding:16px}
h2{color:#38BDF8;margin:0 0 16px}
h3{color:#93C5FD;margin:16px 0 8px}
button{background:#2563EB;color:#fff;border:0;border-radius:8px;padding:8px 14px;margin:2px;cursor:pointer;font-size:14px}
button:hover{background:#1D4ED8}
input,select{background:#1E293B;color:#fff;border:1px solid #334155;border-radius:6px;padding:8px;font-size:14px}
.row{display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin:4px 0;padding:8px;border-radius:8px;background:#111827}
.card{background:#0F172A;border-radius:12px;padding:16px;margin:12px 0}
.small{font-size:12px;color:#94A3B8}
label{font-size:14px}
</style></head><body>
<h2>CobraTV &mdash; Web Admin</h2>
<div class=card><h3>Grupe</h3><div id=groups></div>
<div class=row style="margin-top:12px"><input id=newGroup placeholder="Ime nove grupe" style="flex:1"><button onclick=addGroup()>Dodaj grupu</button></div></div>
<div class=card><h3>Kanali</h3>
<div class=row><label>Grupa:</label><select id=grpSel onchange=renderChannels()></select></div>
<div id=channels></div></div>
<script>
const S = __STATE__;
function post(d){const b=new URLSearchParams(d);return fetch('/action',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:b.toString()}).then(()=>load())}
function esc(s){return (s||'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;')}
function load(){location.reload()}
function move(arr,i,dir){const j=i+dir;if(j<0||j>=arr.length)return;const t=arr[i];arr[i]=arr[j];arr[j]=t}
function allGroups(){
  const custom = S.customGroups || [];
  const fromChannels = {};
  (S.channels||[]).forEach(c=>{if(c.group)fromChannels[c.group]=1});
  const all = new Set([...custom, ...Object.keys(fromChannels)]);
  const order = S.groupOrder || [];
  const ordered = order.filter(g=>all.has(g));
  const rest = [...all].filter(g=>!order.includes(g));
  return [...ordered, ...rest];
}
function renderGroups(){
  const el=document.getElementById('groups');el.innerHTML='';
  const groups = allGroups();
  groups.forEach((g,i)=>{
    const d=document.createElement('div');d.className='row';
    d.innerHTML=`<b style="flex:1;min-width:120px">\${esc(g)}</b>
     <button onclick="upG('\${esc(g)}')">↑</button>
     <button onclick="downG('\${esc(g)}')">↓</button>
     <input value="\${esc(S.aliases[g]||g)}" id="rn_\${i}" size=14>
     <button onclick="renameG('\${esc(g)}',\${i})">Preimenuj</button>
     <label class=small><input type=checkbox \${S.hiddenGroups.includes(g)?'checked':''} onclick="hideG('\${esc(g)}',this.checked)"> sakrij</label>
     <button onclick="delG('\${esc(g)}')">Obriši</button>`;
    el.appendChild(d);
  });
}
function upG(g){const a=allGroups();const i=a.indexOf(g);move(a,i,-1);post({action:'reorderGroups',order:a.join('|')})}
function downG(g){const a=allGroups();const i=a.indexOf(g);move(a,i,1);post({action:'reorderGroups',order:a.join('|')})}
function renameG(old,i){const n=document.getElementById('rn_'+i).value.trim();if(n&&n!==old)post({action:'renameGroup',old:old,new:n})}
function addGroup(){const n=document.getElementById('newGroup').value.trim();if(n)post({action:'addGroup',name:n})}
function delG(g){if(confirm('Obrisati grupu '+g+'?'))post({action:'deleteGroup',name:g})}
function hideG(g,v){post({action:'toggleHideGroup',group:g,on:v?'1':''})}
function renderChannels(){
  const sel=document.getElementById('grpSel');
  const groups = allGroups();
  sel.innerHTML = groups.map(g=>`<option \${g===sel.value?'selected':''}>\${esc(g)}</option>`).join('');
  const g = sel.value || groups[0];
  if(!g){document.getElementById('channels').innerHTML='';return;}
  const customOrder = S.members && S.members[g];
  let list;
  if(customOrder && customOrder.length){
    list = customOrder.map(u=>S.channels.find(c=>c.url===u)||{url:u,name:u,group:g});
  } else {
    list = (S.channels||[]).filter(c=>c.group===g);
  }
  const el=document.getElementById('channels');
  if(!list.length){el.innerHTML='<p style="color:#94A3B8;padding:12px">Nema kanala u ovoj grupi</p>';return;}
  el.innerHTML='';
  list.forEach((c,i)=>{
    const d=document.createElement('div');d.className='row';
    const opts=groups.map(x=>`<option \${x===g?'selected':''}>\${esc(x)}</option>`).join('');
    d.innerHTML=`<b style="flex:1;min-width:150px">\${esc(c.name)}</b>
     <button onclick="cup('\${esc(c.url)}')">↑</button>
     <button onclick="cdown('\${esc(c.url)}')">↓</button>
     <select id="mv_\${i}">\${opts}</select>
     <button onclick="moveC('\${esc(c.url)}',\${i})">Premjesti</button>
     <label class=small><input type=checkbox \${S.hiddenChannels.includes(c.url)?'checked':''} onclick="hideC('\${esc(c.url)}',this.checked)"> sakrij</label>`;
    el.appendChild(d);
  });
  el._urls=list.map(c=>c.url);el._group=g;
}
function cOrder(){return document.getElementById('channels')._urls}
function cup(u){const a=cOrder();const i=a.indexOf(u);move(a,i,-1);post({action:'reorderChannels',group:document.getElementById('channels')._group,order:a.join('|')})}
function cdown(u){const a=cOrder();const i=a.indexOf(u);move(a,i,1);post({action:'reorderChannels',group:document.getElementById('channels')._group,order:a.join('|')})}
function moveC(u,i){const to=document.getElementById('mv_'+i).value;const from=document.getElementById('channels')._group;if(to!==from)post({action:'moveChannel',url:u,from:from,to:to})}
function hideC(u,v){post({action:'toggleHideChannel',url:u,on:v?'1':''})}
renderGroups();renderChannels();
</script></body></html>'''.replaceAll('__STATE__', json);
  }
}
