(() => {
 const API='http://127.0.0.1:9527/api',CTL='/data/adb/honk/scripts/honk-ctl', $=id=>document.getElementById(id);
 const statusText=$('status-text'),statusDot=$('status-dot'),output=$('output'),policy=$('cellular-only');let busy=false;
 const setStatus=(t,s='idle')=>{statusText.textContent=t;statusDot.className='dot '+s};
 const showOutput=v=>{output.textContent=String(v||'').trim()||'命令已执行'};
 const bridge=window.ksu||window.KernelSU||null;
 const invoke=(command,done)=>{if(!bridge||typeof bridge.exec!=='function')return false;const shell='/system/bin/sh -c '+JSON.stringify(command);const calls=[()=>bridge.exec(shell,{},done),()=>bridge.exec(shell,done),()=>bridge.exec(command,{},done),()=>bridge.exec(command,done)];for(const call of calls){try{call();return true}catch(_){}}return false};
 const run=(args,done)=>{const ok=invoke(CTL+' '+args,(code,stdout,stderr)=>{const result=[stdout,stderr].map(x=>String(x||'').trim()).filter(Boolean).join('\n');showOutput(result);if(done)done(Number(code)||0,result)});if(!ok){setStatus('管理器命令通道不可用','warn');showOutput('无法调用管理器 shell bridge。请在终端执行：su -c "'+CTL+' '+args+'"')}return ok};
 const parseStatus=text=>{const running=/running:\s+yes/i.test(text),wan=(text.match(/^\s*wan:\s*(.+)$/mi)||[,'—'])[1].trim(),version=(text.match(/^\s*version:\s*(.+)$/mi)||[,'—'])[1].trim(),cellular=/cellular only:\s+yes/i.test(text);$('wan-value').textContent=wan;$('version-value').textContent=version;policy.checked=cellular;$('policy-pill').textContent=cellular?'仅蜂窝':'所有网络';$('policy-hint').textContent=cellular?'当前策略：仅代理蜂窝接口，Wi-Fi/其他网络直连':'当前策略：跟随默认出口，Wi-Fi 也会进入代理';setStatus(running?'核心正在运行':'核心未运行',running?'ok':'warn');$('status-meta').textContent=(running?'透明代理服务已启动':'等待启动或等待符合策略的网络')+' · WAN '+wan};
 const refresh=()=>{if(busy)return;run('status',(code,text)=>{if(text)parseStatus(text)});fetch(API,{mode:'no-cors',cache:'no-store'}).catch(()=>{})};
 const action=(label,args)=>{if(busy)return;busy=true;setStatus(label+'…','busy');run(args,code=>{busy=false;setStatus(code===0?label+'命令已完成':label+'失败，请查看输出',code===0?'ok':'warn');setTimeout(refresh,700)})};
 policy.addEventListener('change',()=>{const enabled=policy.checked;$('policy-pill').textContent=enabled?'仅蜂窝':'所有网络';$('policy-hint').textContent=enabled?'正在切换为仅代理蜂窝网络…':'正在切换为代理所有默认网络…';action('切换网络策略','set-cellular-only '+(enabled?'1':'0'))});
 $('start').addEventListener('click',()=>action('启动','start'));$('stop').addEventListener('click',()=>action('停止','stop'));$('refresh').addEventListener('click',refresh);
 $('geo').addEventListener('click',()=>{setStatus('正在更新 Geo 数据','busy');const ok=invoke('( '+CTL+' fetch-geo >/data/adb/honk/run/geo.log 2>&1 & )',()=>{setStatus('Geo 更新任务已提交','ok');showOutput('Geo 更新在后台执行，日志：/data/adb/honk/run/geo.log')});if(!ok)showOutput('请执行 su -c "'+CTL+' fetch-geo"')});
 $('diag').addEventListener('click',()=>action('生成诊断','diag'));$('logs').addEventListener('click',()=>action('读取日志','log 160'));
 $('copy').addEventListener('click',async()=>{try{await navigator.clipboard.writeText('http://127.0.0.1:9527/ui/');setStatus('Doona 地址已复制','ok')}catch(_){showOutput('http://127.0.0.1:9527/ui/');setStatus('地址已显示在运行输出中，请长按复制','warn')}});
 refresh();if(bridge&&typeof bridge.exec==='function')setInterval(refresh,6000);
})();