(()=>{(function(){if(window!==window.top||window.__netwichHUDInitialized)return;window.__netwichHUDInitialized=!0;let l=null,t=null,u=null,m=null,v=!1,h=!1,w=null;function g(e){return!e||e<=0?"0 B":e>=1073741824?(e/1073741824).toFixed(1)+" GB":e>=1048576?(e/1048576).toFixed(1)+" MB":e>=1024?(e/1024).toFixed(0)+" KB":e+" B"}function D(e){return!e||e<=0?"0 B/s":`${g(e)}/s`}function H(e){let n=e.split(".").pop()?.toLowerCase()||"";return["mp4","mov","webm","mkv","avi"].includes(n)?"\u{1F3AC}":["zip","rar","7z","tar","gz","dmg"].includes(n)?"\u{1F4E6}":["mp3","wav","flac","m4a"].includes(n)?"\u{1F3B5}":["png","jpg","jpeg","webp","svg","gif"].includes(n)?"\u{1F5BC}\uFE0F":["pdf","doc","docx","txt","epub"].includes(n)?"\u{1F4C4}":["exe","pkg","app","iso"].includes(n)?"\u{1F4BF}":"\u26A1"}function M(){if(t&&l&&document.contains(l))return t;let e=document.getElementById("netwich-download-hud-host");if(e)l=e;else{l=document.createElement("div"),l.id="netwich-download-hud-host",l.style.cssText="all: initial; position: fixed; top: 16px; right: 20px; z-index: 2147483647; pointer-events: none;";let s=document.body||document.documentElement;s&&s.appendChild(l)}return l.shadowRoot?(t=l.shadowRoot,t):(t=l.attachShadow({mode:"open"}),t.innerHTML=`
      <style>
        * {
          box-sizing: border-box;
          margin: 0;
          padding: 0;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
          -webkit-font-smoothing: antialiased;
        }

        .hud-container {
          pointer-events: auto;
          position: relative;
        }

        /* Full Card */
        .hud-card {
          width: 304px;
          border-radius: 16px;
          background: rgba(10, 11, 14, 0.94);
          backdrop-filter: blur(22px);
          -webkit-backdrop-filter: blur(22px);
          border: 1px solid rgba(255, 255, 255, 0.10);
          box-shadow: 0 20px 48px rgba(0, 0, 0, 0.65);
          color: #ffffff;
          overflow: hidden;
          transition: transform 0.25s cubic-bezier(0.16, 1, 0.3, 1), opacity 0.2s ease;
          transform: translateY(-14px) scale(0.97);
          opacity: 0;
          display: block;
        }

        .hud-card.visible {
          transform: translateY(0) scale(1);
          opacity: 1;
        }

        .hud-card.minimized {
          display: none !important;
        }

        /* Mini Floating Pill (when minimized) */
        .hud-mini-pill {
          display: none;
          align-items: center;
          gap: 8px;
          padding: 7px 12px;
          border-radius: 999px;
          background: rgba(10, 11, 14, 0.94);
          backdrop-filter: blur(20px);
          -webkit-backdrop-filter: blur(20px);
          border: 1px solid rgba(255, 255, 255, 0.12);
          box-shadow: 0 12px 32px rgba(0, 0, 0, 0.55);
          cursor: pointer;
          color: #ffffff;
          font-size: 11.5px;
          font-weight: 600;
          transition: transform 0.2s cubic-bezier(0.16, 1, 0.3, 1), background 0.2s;
        }

        .hud-mini-pill:hover {
          background: rgba(24, 25, 30, 0.96);
          transform: scale(1.03);
        }

        .hud-mini-pill.visible {
          display: flex !important;
        }

        .pill-speed {
          color: #38d69e;
          font-weight: 600;
        }

        .hud-header {
          display: flex;
          align-items: center;
          justify-content: space-between;
          padding: 10px 12px 8px 12px;
          border-bottom: 1px solid rgba(255, 255, 255, 0.08);
          background: rgba(255, 255, 255, 0.02);
        }

        .hud-brand {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 11.5px;
          font-weight: 600;
          color: rgba(255, 255, 255, 0.72);
        }

        .hud-dot {
          width: 6px;
          height: 6px;
          border-radius: 50%;
          background: #38d69e;
          box-shadow: 0 0 6px rgba(56, 214, 158, 0.5);
        }

        .hud-controls {
          display: flex;
          align-items: center;
          gap: 2px;
        }

        .hud-btn-icon {
          background: transparent;
          border: none;
          color: #8e8e93;
          font-size: 13px;
          cursor: pointer;
          width: 22px;
          height: 22px;
          display: flex;
          align-items: center;
          justify-content: center;
          border-radius: 6px;
          transition: background 0.15s, color 0.15s;
        }

        .hud-btn-icon:hover {
          background: rgba(255, 255, 255, 0.12);
          color: #ffffff;
        }

        .hud-body {
          padding: 12px;
          display: flex;
          gap: 10px;
        }

        .hud-icon-box {
          width: 38px;
          height: 38px;
          border-radius: 10px;
          background: rgba(255, 255, 255, 0.08);
          border: 1px solid rgba(255, 255, 255, 0.12);
          display: flex;
          align-items: center;
          justify-content: center;
          font-size: 18px;
          flex-shrink: 0;
        }

        .hud-info {
          flex: 1;
          min-width: 0;
          display: flex;
          flex-direction: column;
          gap: 3px;
        }

        .hud-filename {
          font-size: 12.5px;
          font-weight: 600;
          color: #ffffff;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        .hud-status-line {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 11px;
          color: rgba(255, 255, 255, 0.58);
        }

        .hud-speed {
          color: #38d69e;
          font-weight: 600;
          font-feature-settings: "tnum";
        }

        .hud-progress-wrap {
          margin-top: 5px;
          position: relative;
          height: 4px;
          background: rgba(255, 255, 255, 0.14);
          border-radius: 999px;
          overflow: hidden;
        }

        .hud-progress-bar {
          height: 100%;
          width: 0%;
          background: #ffffff;
          border-radius: 999px;
          transition: width 0.25s ease;
        }

        .hud-progress-bar.completed {
          background: #38d69e;
        }

        /* Acceleration Badge Strip */
        .hud-accel-strip {
          margin: 0 12px 6px 12px;
          padding: 4px 8px;
          border-radius: 999px;
          background: rgba(255, 255, 255, 0.06);
          border: 1px solid rgba(255, 255, 255, 0.10);
          display: flex;
          align-items: center;
          justify-content: space-between;
          font-size: 10px;
          color: rgba(255, 255, 255, 0.78);
          font-weight: 600;
        }

        .hud-footer {
          padding: 6px 12px 10px 12px;
          display: flex;
          align-items: center;
          justify-content: space-between;
          font-size: 11px;
        }

        .hud-percent {
          font-weight: 600;
          color: #ffffff;
          font-feature-settings: "tnum";
        }

        .hud-actions {
          display: flex;
          gap: 6px;
        }

        .hud-btn {
          background: #f4f4f6;
          border: 1px solid #f4f4f6;
          color: #000000;
          font-size: 11px;
          font-weight: 600;
          padding: 4px 11px;
          border-radius: 999px;
          cursor: pointer;
          transition: background 0.15s ease;
        }

        .hud-btn:hover {
          background: #ffffff;
          border-color: #ffffff;
        }
      </style>

      <div class="hud-container" id="container">
        <!-- Full Card -->
        <div class="hud-card" id="card">
          <div class="hud-header">
            <div class="hud-brand">
              <img src="${api.runtime.getURL("icons/icon-32.png")}" alt="Netwich" style="width: 15px; height: 15px; border-radius: 3px; object-fit: contain; vertical-align: middle;" />
              <div class="hud-dot" id="dot"></div>
              <span id="header-title">Netwich Download</span>
            </div>
            <div class="hud-controls">
              <button class="hud-btn-icon" id="minimize-btn" title="Minimize to Pill">
                <svg width="10" height="2" viewBox="0 0 10 2" fill="currentColor"><rect width="10" height="2" rx="1"></rect></svg>
              </button>
              <button class="hud-btn-icon" id="close-btn" title="Dismiss">\u2715</button>
            </div>
          </div>

          <div class="hud-body">
            <div class="hud-icon-box" id="file-icon">\u26A1</div>
            <div class="hud-info">
              <div class="hud-filename" id="filename">Preparing download...</div>
              <div class="hud-status-line">
                <span id="status-text">Connecting...</span>
                <span id="dot-sep" style="display:none;">\u2022</span>
                <span class="hud-speed" id="speed" style="display:none;"></span>
              </div>
              <div class="hud-progress-wrap">
                <div class="hud-progress-bar" id="progress-bar"></div>
              </div>
            </div>
          </div>

          <div class="hud-accel-strip" id="accel-strip">
            <span id="accel-label">\u26A1 Multi-Link Turbo</span>
            <span id="accel-detail">8 Parallel Streams</span>
          </div>

          <div class="hud-footer">
            <div class="hud-percent" id="percent">0%</div>
            <div class="hud-actions">
              <button class="hud-btn" id="open-app-btn">Open App</button>
            </div>
          </div>
        </div>

        <!-- Mini Floating Pill -->
        <div class="hud-mini-pill" id="mini-pill" title="Click to expand">
          <span>\u26A1</span>
          <span id="pill-info">Downloading...</span>
          <span class="pill-speed" id="pill-speed"></span>
        </div>
      </div>
    `,t.getElementById("close-btn")?.addEventListener("click",()=>{if(h=!0,u?.id)try{sessionStorage.setItem("netwich_dismissed_"+u.id,"1")}catch{}k()}),t.getElementById("minimize-btn")?.addEventListener("click",()=>{v=!0,B()}),t.getElementById("mini-pill")?.addEventListener("click",()=>{v=!1,B()}),t.getElementById("open-app-btn")?.addEventListener("click",()=>{chrome.runtime.sendMessage({type:"OPEN_APP"})}),t)}function B(){if(!t)return;let e=t.getElementById("card"),n=t.getElementById("mini-pill");v?(e?.classList.add("minimized"),n?.classList.add("visible")):(e?.classList.remove("minimized"),n?.classList.remove("visible"))}function z(e,n=!1){if(h&&w===e.id)return;try{if(sessionStorage.getItem("netwich_dismissed_"+e.id)==="1")return}catch{}if(!n){if(!t)return;let r=t.getElementById("card"),C=t.getElementById("mini-pill");if(!(r?.classList.contains("visible")||C?.classList.contains("visible")))return}w!==e.id&&(h=!1,w=e.id);let i=M();u=e,m&&(clearTimeout(m),m=null);let S=i.getElementById("card"),E=i.getElementById("filename"),s=i.getElementById("status-text"),o=i.getElementById("speed"),d=i.getElementById("dot-sep"),a=i.getElementById("progress-bar"),x=i.getElementById("percent"),_=i.getElementById("file-icon"),c=i.getElementById("header-title"),p=i.getElementById("dot"),f=i.getElementById("accel-strip"),b=i.getElementById("accel-label"),y=i.getElementById("accel-detail"),L=i.getElementById("pill-info"),P=i.getElementById("pill-speed");E&&(E.textContent=e.filename),_&&(_.textContent=H(e.filename));let I=Math.min(100,Math.max(0,Math.round((e.progress||0)*100)));if(x&&(x.textContent=`${I}%`),a&&(a.style.width=`${I}%`),L){let r=g(e.downloadedBytes);L.textContent=`${r} (${I}%)`}if(P&&(P.textContent=e.speedBytesPerSec>0?D(e.speedBytesPerSec):""),e.isCompleted||e.status==="completed")c&&(c.textContent="Download Complete"),s&&(s.textContent=`Saved (${g(e.totalBytes)})`),o&&(o.style.display="none"),d&&(d.style.display="none"),f&&(f.style.display="none"),p&&(p.style.background="#30D158",p.style.boxShadow="0 0 10px #30D158"),a&&(a.classList.add("completed"),a.style.width="100%"),x&&(x.textContent="100%"),m=setTimeout(()=>{if(h=!0,u?.id)try{sessionStorage.setItem("netwich_dismissed_"+u.id,"1")}catch{}k()},4e3);else if(e.status==="failed")c&&(c.textContent="Download Failed"),s&&(s.textContent="Network connection lost"),o&&(o.style.display="none"),d&&(d.style.display="none"),f&&(f.style.display="none"),p&&(p.style.background="#FF453A",p.style.boxShadow="0 0 8px #FF453A");else{if(c&&(c.textContent="Netwich Accelerating"),a&&a.classList.remove("completed"),e.totalBytes>0){let r=g(e.downloadedBytes),C=g(e.totalBytes);s&&(s.textContent=`${r} of ${C}`)}else s&&(s.textContent="Chunking & accelerating...");if(e.speedBytesPerSec>0?(o&&(o.textContent=D(e.speedBytesPerSec),o.style.display="inline"),d&&(d.style.display="inline")):(o&&(o.style.display="none"),d&&(d.style.display="none")),f){f.style.display="flex";let r=e.linksCount||1;r>=2?(b&&(b.textContent=`Multi-Link (${r} active adapters)`),y&&(y.textContent="Dynamic chunking")):(b&&(b.textContent="Parallel Multi-Stream"),y&&(y.textContent="Single active link"))}}S?.classList.add("visible"),B()}function k(){if(!t)return;let e=t.getElementById("card"),n=t.getElementById("mini-pill");e?.classList.remove("visible"),n?.classList.remove("visible")}chrome.runtime.onMessage.addListener((e,n,i)=>{e.type==="NETWICH_SHOW_DOWNLOAD"?e.download&&(z(e.download,!0),i({success:!0})):e.type==="NETWICH_DOWNLOAD_PROGRESS"?e.download&&(z(e.download,!1),i({success:!0})):e.type==="NETWICH_HIDE_DOWNLOAD"&&(k(),i({success:!0}))})})();})();
