'use strict';
// Use the role validated via Supabase, never a profile or role from URL/storage.
const WCB_ENTRY=(()=>{
 function destination(role,search=''){
  if(role!=='admin'||new URLSearchParams(search).get('modo')==='equipe')return null;
  return 'gestao-pro.html';
 }
 return {destination};
})();
if(typeof module!=='undefined'&&module.exports)module.exports=WCB_ENTRY;
