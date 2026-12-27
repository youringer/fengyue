
function getFavs(){try{return JSON.parse(localStorage.getItem('fy_favs')||'[]');}catch(e){return [];}}
function toggleFav(id,name,cover,finish){var a=getFavs(),found=false,n=[];for(var i=0;i<a.length;i++){if(a[i].id==id){found=true;a[i].finish=finish;n.push(a[i]);}else{n.push(a[i]);}}if(!found){n.push({id:id,name:name,cover:cover||'',finish:finish||0});}saveFavs(n);renderFav(id);var box=document.getElementById('shelf');if(box)loadShelf();}
function renderFav(id){var el=document.getElementById('favbtn');if(!el)return;var a=getFavs(),has=false;for(var i=0;i<a.length;i++){if(a[i].id==id)has=true;}el.innerHTML=has?'✓ 已在书架':'＋ 加入书架';}
function getMeta(){try{var m=JSON.parse(localStorage.getItem('fy_meta')||'{}');
  if(m._d&&m._d===new Date().toDateString())return m;return {};}catch(e){return {};}}
function saveMeta(m){try{m._d=new Date().toDateString();localStorage.setItem('fy_meta',JSON.stringify(m));}catch(e){}}
function loadShelf(){var a=getFavs(),box=document.getElementById('shelf');if(!box)return;if(a.length==0){box.innerHTML='<div class="empty">书架还是空的<br>搜索小说后点「加入书架」即可收藏</div>';return;}
  renderShelf(a);loadShelfMeta(a);}
function renderShelf(a){var box=document.getElementById('shelf');if(!box)return;
  var colors=['#D9412A','#EF5038','#8a9a6a','#7a8fa8','#a8829a','#a8945a'];
  var prog={};try{prog=JSON.parse(localStorage.getItem('fy_prog')||'{}');}catch(e){}
  var meta=getMeta();var h='<ul class="list">';
  for(var i=0;i<a.length;i++){var c=colors[i%colors.length];var nm=a[i].name||'未命名';var cv=a[i].cover||'';
    var covstyle=cv?('background-image:url('+cv+');background-size:cover;background-position:center'):('background:'+c);
    var p=prog[a[i].id];var progTxt=p&&p.t?('读到 '+p.t+(p.para&&p.para>0?('·第'+(p.para+1)+'段'):'')):'';
    var fin=a[i].finish==1?'完结':'连载';var bg=((a[i].finish==1)?'#7a8fa8':'#D9412A');
    // 已更新判断：连载书 + 有进度 + 读到的章节 != 最新章节 + 最新章在读完时间之后
    if(a[i].finish!=1&&p&&p.iid){var mt=meta[a[i].id];
      if(mt&&mt.last_iid&&mt.last_iid!=p.iid){fin='已更新';bg='#E8791E';}}
    var badge='<span class="upd-badge" style="background:'+bg+'">'+fin+'</span>';
    var pbadge=progTxt?('<span class="prog-badge">'+esc(progTxt)+'</span>'):'';
    h+='<li><a href="/book/'+a[i].id+'"><div class="bookcard"><div class="cover" style="'+covstyle+'">'+(cv?'':esc(nm.substring(0,1)))+badge+pbadge+'</div><div class="binfo"><div class="ttl">'+esc(nm)+'</div><div class="meta">'+(progTxt?'继续阅读 →':'点击进入目录 →')+'</div></div></div></a></li>';}
  box.innerHTML=h+'</ul>';}
function loadShelfMeta(a){var meta=getMeta();var ids=[];for(var i=0;i<a.length;i++){if(a[i].finish!=1&&!meta[a[i].id])ids.push(a[i].id);}
  if(!ids.length)return;var x=new XMLHttpRequest();
  x.open('GET','/api/bookmeta?ids='+encodeURIComponent(ids.join(',')),true);
  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;
    try{var j=JSON.parse(x.responseText),m=getMeta(),mm=j.meta||{};
      for(var k in mm){if(mm.hasOwnProperty(k))m[k]=mm[k];}
      saveMeta(m);renderShelf(getFavs());}catch(e){}};x.send();}
// ===== 书架云端同步 =====
function syncShelf(){var u=document.getElementById('__fy_user');if(!u||!u.value)return;var a=getFavs();var xhr=new XMLHttpRequest();xhr.open('POST','/api/shelf',true);xhr.setRequestHeader('Content-Type','application/x-www-form-urlencoded');xhr.send('user='+encodeURIComponent(u.value)+'&items='+encodeURIComponent(JSON.stringify(a)));}
function fetchShelf(){var u=document.getElementById('__fy_user');if(!u||!u.value)return;var xhr=new XMLHttpRequest();xhr.onreadystatechange=function(){if(xhr.readyState!==4)return;if(xhr.status===200){try{var j=JSON.parse(xhr.responseText);var items=j.items||[];var local=getFavs();var ids={};for(var i=0;i<local.length;i++)ids[local[i].id]=true;var merged=false;for(var i=0;i<items.length;i++){if(!ids[items[i].id]){local.push(items[i]);ids[items[i].id]=true;merged=true;}}if(merged){saveFavsSilent(local);}var box=document.getElementById('shelf');if(box)loadShelf();}catch(e){}}};xhr.open('GET','/api/shelf?user='+encodeURIComponent(u.value),true);xhr.send();}
// 静态保存：只写 localStorage，不再调用 syncShelf（避免与 fetchShelf 互相触发造成重复上传）
function saveFavsSilent(a){try{localStorage.setItem('fy_favs',JSON.stringify(a));}catch(e){}}
// 带同步的保存：写 localStorage 并上传云端
function saveFavs(a){saveFavsSilent(a);syncShelf();}
var FONTS=[15,17,19,21,23],LINES=[1.6,1.9,2.2];
function getRead(){try{var o=JSON.parse(localStorage.getItem('fy_read')||'{}');return {font:o.font||1,line:o.line||1,night:o.night||0};}catch(e){return {font:1,line:1,night:0};}}
function saveRead(o){try{localStorage.setItem('fy_read',JSON.stringify(o));}catch(e){}}
function applyRead(){var o=getRead(),b=document.getElementById('rbody');if(b){b.style.fontSize=FONTS[o.font]+'px';b.style.lineHeight=LINES[o.line];}if(o.night){document.body.className='night';}else{document.body.className='';}var ps=localStorage.getItem('fy_powersave');if(ps==='1'){document.body.className='powersave';var nb=document.getElementById('nightbtn');if(nb)nb.style.display='none';}var fs=document.getElementById('fs'+(o.font+1));if(fs)fs.className='sel';var ls=document.getElementById('ls'+(o.line+1));if(ls)ls.className='sel';var nb=document.getElementById('nightbtn');if(nb)nb.className=o.night?'sel':'';}
function setFont(n){var o=getRead();o.font=n;saveRead(o);applyRead();}
function setLine(n){var o=getRead();o.line=n;saveRead(o);applyRead();}
function toggleNight(){var o=getRead();o.night=o.night?0:1;saveRead(o);applyRead();}
// ===== 翻页模式浮层（夜间/白色/护眼/ sepia 四种）=====
function applyPageMode(){var pm=localStorage.getItem('fy_pagemode')||'normal';var bd=document.body;var cs=bd.className.split(' '),kept=[];for(var i=0;i<cs.length;i++){if(cs[i].indexOf('pm-')!==0&&cs[i]!=='')kept.push(cs[i]);}bd.className=kept.join(' ');if(pm!=='normal'){bd.className+=' pm-'+pm;}}
function togglePageMode(){var pm=localStorage.getItem('fy_pagemode')||'normal';var modes=['normal','night','sepia','green'];var i=modes.indexOf(pm);i=(i+1)%modes.length;pm=modes[i];localStorage.setItem('fy_pagemode',pm);applyPageMode();var box=document.getElementById('pagemodePop');if(box)box.style.display='none';}
function setPageMode(pm){localStorage.setItem('fy_pagemode',pm);applyPageMode();
  var names=['normal','night','sepia','green'];for(var i=0;i<names.length;i++){var e=document.getElementById('pm-'+names[i]);if(e)e.className=(names[i]===pm?'sel':'');}}
// ===== 离线缓存：带 LRU 大小限制（防止 localStorage 溢出占用过多内存）=====
var OFFLINE_MAX_BYTES = 3*1024*1024;   // localStorage 最多占用 3MB
var OFFLINE_MAX_PER_BOOK = 120;         // 每本书最多缓存 120 章
function _offlineSize(){try{return (localStorage.getItem('fy_offline')||'').length;}catch(e){return 0;}}
function _offlineLruTrim(){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');var all=[];for(var b in o){var chs=o[b];for(var i in chs){all.push({bid:b,iid:i,at:chs[i].at||0});}}all.sort(function(a,c){return a.at-c.at;});var total=_offlineSize();while(total>OFFLINE_MAX_BYTES&&all.length){var e=all.shift();if(o[e.bid]){delete o[e.bid][e.iid];if(Object.keys(o[e.bid]).length===0)delete o[e.bid];total=_offlineSize();}}localStorage.setItem(k,JSON.stringify(o));return true;}catch(e){return false;}}
function cacheChapter(bid,iid,title,body){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');o[bid]=o[bid]||{};var cs=Object.keys(o[bid]);if(cs.length>=OFFLINE_MAX_PER_BOOK&&!o[bid][iid]){alert('《'+bid+'》已缓存'+cs.length+'章，已达每本书上限，请删除旧章节后再缓存。');return false;}o[bid][iid]={t:title,b:body,at:Date.now()};_offlineLruTrim();localStorage.setItem(k,JSON.stringify(o));return true;}catch(e){return false;}}
function getCached(bid){try{return (JSON.parse(localStorage.getItem('fy_offline')||'{}')[bid])||{};}catch(e){return {};}}
function delCached(bid,iid){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');if(o[bid]){delete o[bid][iid];if(Object.keys(o[bid]).length===0)delete o[bid];localStorage.setItem(k,JSON.stringify(o));}}catch(e){}}
function renderOffline(){var box=document.getElementById('offlinebox');if(!box)return;var books=JSON.parse(localStorage.getItem('fy_offline')||'{}');var keys=Object.keys(books);if(!keys.length){box.innerHTML='<div class="empty">还没有缓存章节<br>阅读时点「缓存本章」即可离线阅读</div>';return;}var h='';for(var b=0;b<keys.length;b++){var bid=keys[b],chs=books[bid],cs=Object.keys(chs);h+='<div class="section-title">书 '+bid+' · '+cs.length+' 章已缓存</div><ul class="list">';for(var c=0;c<cs.length;c++){var ch=chs[cs[c]];h+='<li><a href="javascript:showCached(\''+bid+'\',\''+cs[c]+'\')"><div class="ttl">'+ch.t+'</div><div class="meta">点击离线阅读 · 第'+(c+1)+'章</div></a></li>';}h+='</ul>';}box.innerHTML=h;}
function showCached(bid,iid){var ch=getCached(bid)[iid];if(!ch)return;var box=document.getElementById('offlinebox');box.innerHTML='<div class="art"><h2>'+ch.t+'</h2><div class="body" id="rbody">'+ch.b+'</div></div><a class="nav" href="javascript:renderOffline()">← 返回缓存列表</a>';applyRead();}
// 整本书离线缓存：分批缓存，受 per-book 上限保护
function cacheBook(bid,total){var cap=Math.min(total,OFFLINE_MAX_PER_BOOK);if(!confirm('要把《'+bid+'》前 '+cap+' 章缓存到本地吗？（每本书最多缓存'+OFFLINE_MAX_PER_BOOK+'章，已有缓存会优先保留）断网也能阅读。'))return; var btn=event&&event.target?event.target:null; if(btn){btn.textContent='缓存中…';btn.style.opacity=.6;} (function next(i){ if(i>cap){ if(btn){btn.textContent='✓ 已缓存 '+cap+' 章';btn.style.background='#7a8fa8';} alert('前 '+cap+' 章缓存完成，断网也可在「离线缓存」里阅读。'); return; } var xhr=new XMLHttpRequest(); xhr.open('GET','/read/'+bid+'/'+i,true); xhr.onreadystatechange=function(){ if(xhr.readyState===4&&xhr.status===200){ var m=xhr.responseText.match(new RegExp('<div class="body" id="rbody">([\s\S]*)</div></div><a class="nav"')); var body=m?m[1]:''; cacheChapter(bid,i,'第'+i+'章',body); if(btn){btn.textContent='缓存中 ('+i+'/'+cap+')';} setTimeout(function(){next(i+1);},150);} else if(xhr.readyState===4){ setTimeout(function(){next(i+1);},300);} }; xhr.send(); })(1); }
// ===== 信息流无限滚动（ES5，兼容 iOS6）=====
var feedLoading=false, feedDone=false, feedCh='推荐', feedOff=0;
function esc(s){s=String(s==null?'':s);return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/\"/g,'&quot;');}
function feedCardHTML(b){
  var cov=b.cover||'';
  var c=b.color||'#EF5038', first=esc(String(b.name||'书').charAt(0));
  var covstyle = cov ? ('background-image:url('+esc(cov)+');background-size:cover;background-position:center') : ('background:'+esc(c));
  var score=b.score?('<span class="fscore">'+esc(b.score)+'分</span>'):'';
  var tags='';
  if(b.score)tags+='<span class="ftag score">★ '+esc(b.score)+'</span>';
  if(b.category)tags+='<span class="ftag">'+esc(b.category)+'</span>';
  if(b.chapters)tags+='<span class="ftag">'+esc(b.chapters)+'章</span>';
  if(b.shelf&&b.shelf!=='0')tags+='<span class="ftag">'+esc(b.shelf)+'人在读</span>';
  return '<a class="feed" href="/book/'+esc(b.id)+'"><div class="fcov" style="'+covstyle+'">'+(cov?'':first)+'</div>'+
   '<div class="fbody"><div class="frow1"><span class="fname">'+esc(b.name)+'</span>'+score+'</div>'+
   '<div class="fauthor">'+esc(b.author)+'</div><div class="fabs">'+esc(b.abstract)+'</div>'+
   '<div class="ftags">'+tags+'</div></div></a>';
}
function setMore(html){var m=document.getElementById('feedMore');if(m)m.innerHTML=html;}
function loadFeed(){
  if(feedLoading||feedDone)return;
  var list=document.getElementById('feedList');if(!list)return;
  feedLoading=true;
  setMore('<span class="spin"></span>加载中…');
  var xhr=new XMLHttpRequest();
  xhr.onreadystatechange=function(){
    if(xhr.readyState!==4)return;
    feedLoading=false;
    if(xhr.status!==200){setMore('<a href="javascript:;" onclick="loadFeed()">加载失败，点此重试</a>');return;}
    try{
      var j=JSON.parse(xhr.responseText);
      var books=j.books||[];
      for(var i=0;i<books.length;i++)list.innerHTML+=feedCardHTML(books[i]);
      feedOff=j.next_offset;
      feedDone=!j.has_more||books.length===0;
      setMore(feedDone?'— 已经到底啦 —':'<a href="javascript:;" onclick="loadFeed()">上拉加载更多</a>');
    }catch(e){setMore('<a href="javascript:;" onclick="loadFeed()">加载失败，点此重试</a>');}
  };
  xhr.open('GET','/api/feed?channel='+encodeURIComponent(feedCh)+'&offset='+feedOff,true);
  xhr.send();
}
function switchChannel(ch,el){
  var wrap=document.getElementById('channels');
  if(wrap){var as=wrap.getElementsByTagName('a');for(var i=0;i<as.length;i++)as[i].className='';}
  if(el)el.className='on';
  feedCh=ch;feedOff=0;feedDone=false;feedLoading=false;
  var list=document.getElementById('feedList');if(list)list.innerHTML='';
  loadFeed();
}
function doFeedSearch(){
  var el=document.getElementById('fq');if(!el)return;
  var v=el.value.replace(/^\\s+|\\s+$/g,'');
  if(v)location.href='/search?q='+encodeURIComponent(v);
}
function feedScrollCheck(){
  if(feedLoading||feedDone)return;
  var m=document.getElementById('feedMore');if(!m)return;
  var top=document.documentElement.scrollTop||document.body.scrollTop;
  if(top+window.innerHeight>=m.offsetTop-200)loadFeed();
}
// header 搜索框自动填入 URL 的 q 参数（搜索页保留搜索词）
function fillHeaderSearch(){var inputs=document.querySelectorAll('.pc-hsearch input[type=text],form.search input[name=q]');
  if(!inputs||!inputs.length)return;var m=location.search.match(/[?&]q=([^&]*)/);if(!m)return;
  var q='';try{q=decodeURIComponent(m[1]);}catch(e){q=m[1];}
  for(var i=0;i<inputs.length;i++){if(!inputs[i].value)inputs[i].value=q;}}
// 右上角菜单：点击开合，点外部关闭
function toggleMobileMenu(e){if(e)e.stopPropagation();var p=document.getElementById('hdrMenuPop');if(p)p.className=p.className.indexOf('open')>=0?'hdr-menu-pop':'hdr-menu-pop open';}
function togglePcMore(e){if(e)e.stopPropagation();var d=document.getElementById('pcMoreDrop');if(d)d.className=d.className.indexOf('open')>=0?'pc-more-drop':'pc-more-drop open';}
document.onclick=function(){var m=document.getElementById('hdrMenuPop');if(m)m.className='hdr-menu-pop';
  var d=document.getElementById('pcMoreDrop');if(d)d.className='pc-more-drop';};
window.onload=function(){
  applyRead();fillHeaderSearch();var b=document.body;
  // 应用翻页模式
  try{applyPageMode();}catch(e){}
  // 非首页显示顶栏返回按钮（唯一一个）
  if(location.pathname!=='/'){
    var hb=document.getElementById('hdrBack');if(hb)hb.className='hdr-back show';
  }
  if(b.getAttribute('data-tab')){var el=document.getElementById('tab-'+b.getAttribute('data-tab'));if(el)el.className='on';}
  if(b.getAttribute('data-offline'))renderOffline();
  var psb=document.getElementById('psbtn');if(psb){psb.textContent=localStorage.getItem('fy_powersave')==='1'?'开启':'关闭';psb.className=localStorage.getItem('fy_powersave')==='1'?'sel':'';}
  var list=document.getElementById('feedList');
  if(list){
    feedCh=list.getAttribute('data-ch')||'推荐';
    feedOff=parseInt(list.getAttribute('data-off')||'0',10)||0;
    var m=document.getElementById('feedMore');
    feedDone=m?(m.getAttribute('data-more')==='0'):false;
    window.onscroll=feedScrollCheck;
  }
};
// ===== 段评（点击段落浮层）=====
var _pcBid='',_pcIid='',_pcPara=0;
function openParaC(bid,iid,para){
  _pcBid=bid;_pcIid=iid;_pcPara=para;
  var m=document.getElementById('pcMask'),p=document.getElementById('pcPanel');
  if(!m||!p)return;m.className='pc-mask open';p.className='pc-panel open';
  var h=document.getElementById('pcTitle');if(h)h.innerHTML='第 '+(para+1)+' 段 · 段评';
  var box=document.getElementById('pcList');if(box)box.innerHTML='<div class="pc-none">加载中…</div>';
  var x=new XMLHttpRequest();
  x.open('GET','/api/parac?bid='+encodeURIComponent(bid)+'&iid='+encodeURIComponent(iid)+'&para='+para,true);
  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;
    try{var j=JSON.parse(x.responseText),cs=j.comments||[],s='';
      if(!cs.length)s='<div class="pc-none">还没有段评，来说第一句吧</div>';
      for(var i=0;i<cs.length;i++){s+='<div class="pc-item"><b>'+esc(cs[i].user)+'：</b>'+esc(cs[i].text)+'</div>';}
      if(box)box.innerHTML=s;
    }catch(e){if(box)box.innerHTML='<div class="pc-none">加载失败</div>';}};
  x.send();
}
function closeParaC(){var m=document.getElementById('pcMask'),p=document.getElementById('pcPanel');
  if(m)m.className='pc-mask';if(p)p.className='pc-panel';}
function sendParaC(){var i=document.getElementById('pcInput');if(!i||!i.value)return;
  var txt=i.value;i.value='';
  var x=new XMLHttpRequest();x.open('POST','/api/parac',true);
  x.setRequestHeader('Content-Type','application/x-www-form-urlencoded');
  x.onreadystatechange=function(){if(x.readyState===4){openParaC(_pcBid,_pcIid,_pcPara);}};
  x.send('bid='+encodeURIComponent(_pcBid)+'&iid='+encodeURIComponent(_pcIid)+'&para='+_pcPara+'&text='+encodeURIComponent(txt));}
