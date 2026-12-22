if(!window.__p){window.__p=1;const run=()=>{const p=location.pathname,s=sessionStorage,go=(f,ms=700)=>setTimeout(f,ms);
if(p==="/users/sign_in"&&!s.l){s.l=1;go(()=>{document.querySelector('[name="user[email]"]').value="admin@multicarnes.com";document.querySelector('[name="user[password]"]').value="__PW__";document.querySelector('[name="user[password]"]').form.requestSubmit()})}
else if(p==="/"&&!s.a){s.a=1;go(()=>location.href="/payrolls/1")}
else if(p==="/payrolls/1"&&!s.b){s.b=1;go(()=>document.querySelector('a[href$=".pdf"]').click());go(()=>location.href="/payrolls",6000)}
else if(p==="/payrolls"&&!s.c){s.c=1;go(()=>document.querySelector('a[target="_blank"]').click())}};document.addEventListener('turbo:load',()=>run());run()}