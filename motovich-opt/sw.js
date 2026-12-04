const CACHE="motovich-opt-accounting-v44";
const SHELL=["./","./index.html","./cashier.html","./cashier-short.html","./cashier-v2.html","./cashier-v3.html","./manifest.webmanifest","./catalog.json"];

self.addEventListener("install",event=>{
  event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(SHELL)).then(()=>self.skipWaiting()));
});

self.addEventListener("activate",event=>{
  event.waitUntil(
    caches.keys()
      .then(keys=>Promise.all(keys.filter(key=>key.startsWith("motovich-opt-accounting-")&&key!==CACHE).map(key=>caches.delete(key))))
      .then(()=>self.clients.claim())
  );
});

self.addEventListener("fetch",event=>{
  const request=event.request;
  if(request.method!=="GET")return;

  // Never cache Supabase/auth/API traffic or other cross-origin responses.
  // This prevents private account data from being stored in the app shell cache.
  const url=new URL(request.url);
  if(url.origin!==self.location.origin)return;

  if(request.mode==="navigate"){
    event.respondWith(
      fetch(request,{cache:"no-store"}).then(response=>{
        if(response&&response.ok){
          const copy=response.clone();
          caches.open(CACHE).then(cache=>cache.put("./index.html",copy));
        }
        return response;
      }).catch(()=>caches.match(request).then(hit=>hit||caches.match("./index.html")))
    );
    return;
  }

  event.respondWith(
    caches.match(request).then(cached=>{
      const update=fetch(request,{cache:"no-store"}).then(response=>{
        if(response&&response.ok){
          const copy=response.clone();
          caches.open(CACHE).then(cache=>cache.put(request,copy));
        }
        return response;
      });
      return cached||update;
    })
  );
});
