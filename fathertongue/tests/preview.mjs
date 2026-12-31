// Local UI preview only. No model requests, secrets, or extension installation.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
const settings = { model: 'gpt-6-luna', targetLanguage: 'ja', excludedHosts: ['mail.google.com','chatgpt.com','docs.google.com','drive.google.com'], consent: true, paired: true, extensionId: 'a'.repeat(32) };
const mock = `<script>globalThis.ftPreviewMessage=async(m)=>({ok:true,data:m.type==='UI_SETTINGS'?${JSON.stringify(settings)}:m.type==='UI_STATUS'?{apiReady:false,budgetUsd:'5',spentUsd:'0',reservedUsd:'0'}:m.type==='UI_ACTION'?{running:false,done:0,extracted:0,skipped:0}:{}});globalThis.ftPreviewOptions=()=>location.href='options.html';</script>`;
const server = createServer(async (req,res)=>{
 const name=req.url?.slice(1)||'options.html';
 if(!['options.html','popup.html','options.js','popup.js','ui.css'].includes(name)){res.writeHead(404).end();return;}
 let data=await readFile(`dist/extension/${name}`);
 if(name.endsWith('.js'))data=Buffer.from(data.toString().replaceAll('chrome.runtime.sendMessage','globalThis.ftPreviewMessage').replaceAll('chrome.runtime.openOptionsPage','globalThis.ftPreviewOptions'));
 if(name.endsWith('.html'))data=Buffer.from(data.toString().replace('</head>',`${mock}</head>`));
 res.setHeader('Content-Type',name.endsWith('.html')?'text/html; charset=utf-8':name.endsWith('.css')?'text/css':'application/javascript');res.end(data);
});
server.listen(49322,'127.0.0.1',()=>console.log('UI mock preview: http://127.0.0.1:49322/options.html'));
process.once('SIGTERM',()=>server.close());
process.once('SIGINT',()=>server.close());
