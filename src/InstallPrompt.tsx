import {useEffect,useState} from 'react';
import {Download,RefreshCw,X} from 'lucide-react';

type InstallChoiceEvent=Event&{prompt:()=>Promise<void>;userChoice:Promise<{outcome:'accepted'|'dismissed'}>};
export default function InstallPrompt(){
 const [installEvent,setInstallEvent]=useState<InstallChoiceEvent|null>(null),[ios,setIos]=useState(false),[update,setUpdate]=useState<ServiceWorker|null>(null),[dismissed,setDismissed]=useState(false);
 useEffect(()=>{
  const ua=navigator.userAgent,isAppleMobile=/iphone|ipad|ipod/i.test(ua)||(/Macintosh/i.test(ua)&&navigator.maxTouchPoints>1);setIos(isAppleMobile&&!('standalone'in navigator&&(navigator as Navigator&{standalone?:boolean}).standalone));
  const onInstall=(event:Event)=>{event.preventDefault();setInstallEvent(event as InstallChoiceEvent)};
  const onInstalled=()=>{setInstallEvent(null);setIos(false)};
  window.addEventListener('beforeinstallprompt',onInstall);window.addEventListener('appinstalled',onInstalled);
  if('serviceWorker'in navigator){navigator.serviceWorker.getRegistration().then(reg=>{if(!reg)return;if(reg.waiting)setUpdate(reg.waiting);reg.addEventListener('updatefound',()=>{const worker=reg.installing;if(worker)worker.addEventListener('statechange',()=>{if(worker.state==='installed'&&navigator.serviceWorker.controller)setUpdate(worker)})})});navigator.serviceWorker.addEventListener('controllerchange',()=>location.reload())}
  return()=>{window.removeEventListener('beforeinstallprompt',onInstall);window.removeEventListener('appinstalled',onInstalled)}
 },[]);
 if(dismissed||(!installEvent&&!ios&&!update))return null;
 const install=async()=>{if(installEvent){await installEvent.prompt();const result=await installEvent.userChoice;if(result.outcome==='accepted')setInstallEvent(null)}else setDismissed(true)};
 return <aside className="install-prompt" aria-live="polite"><span className="install-mark">{update?<RefreshCw size={20}/>:<Download size={20}/>}</span><div><b>{update?'Atualização pronta':ios?'Instale no iPhone ou iPad':'Instale o Turma em Jogo'}</b><small>{update?'Atualize para usar a versão mais recente.':ios?'No Safari, toque em Compartilhar e depois em “Adicionar à Tela de Início”.':'Acesse como aplicativo no celular ou computador. Os recursos escolares precisam de internet.'}</small></div>{update?<button className="button primary" onClick={()=>update.postMessage('SKIP_WAITING')}>Atualizar</button>:installEvent?<button className="button primary" onClick={()=>void install()}>Instalar</button>:null}<button className="install-close" aria-label="Fechar aviso" onClick={()=>setDismissed(true)}><X size={16}/></button></aside>
}
