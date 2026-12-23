const {createElement:h,useState,useEffect}=require("react")
const {createRoot}=require("react-dom/client")
const money=n=>"₹"+n.toLocaleString("en-IN")
async function api(path,options){
  const r=await fetch("/api/"+path,options)
  if(!r.ok) throw Error(r.status===403?"Access denied":"Request failed. Check the service.")
  return r.json()
}
function Shop(){
  const [list,set]=useState([]), [bag,update]=useState({}), [q,search]=useState("")
  const [note,say]=useState(""),[busy,lock]=useState(false),[stats,show]=useState(null)
  useEffect(()=>{api("products").then(set).catch(e=>say(e.message))},[])
  const selected=list.filter(p=>bag[p.id])
  const total=selected.reduce((n,p)=>n+p.price*bag[p.id],0)
  const button=(s,f,cls="")=>h("button",{onClick:f,disabled:busy,className:cls},s)
  function change(id,d){update({...bag,[id]:Math.min(10,(bag[id]||0)+d)});say("")}
  async function order(){
    lock(true)
    try{
      const items=Object.fromEntries(selected.map(p=>[p.id,bag[p.id]]))
      const r=await api("orders",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({items})})
      update({});say("Order #"+r.id+" confirmed · "+money(r.total)+" · No payment taken")
    }catch(e){say(e.message)}finally{lock(false)}
  }
  async function admin(){
    if(stats)return show(null)
    if(!window.isSecureContext)return alert("Use HTTPS or the localhost SSM tunnel for admin access.")
    const key=prompt("Admin token")
    if(key)try{show(await api("admin",{headers:{Authorization:"Bearer "+key}}))}catch(e){alert(e.message)}
  }
  return h("div",null,
    h("nav",null,h("strong",null,"ShopKart."),h("input",{placeholder:"Search products",onChange:e=>search(e.target.value)}),
      button("Bag · "+Object.values(bag).reduce((a,b)=>a+b,0),()=>location.hash="bag","buy")),
    h("header",null,h("small",null,"THE TECH EDIT   /   01"),h("h1",null,"Welcome to ShopKart."),"Handpicked gear for work and play."),
    h("main",null,...list.filter(p=>p.name.toLowerCase().includes(q.toLowerCase())).map(p=>
      h("article",{key:p.id},h("figure",null,p.icon),h("h3",null,p.name),
        h("div",{className:"row"},money(p.price),button(bag[p.id]?"Added · "+bag[p.id]:"+ Add",()=>change(p.id,1)))))),
    h("section",{id:"bag"},h("h2",null,"Your bag"),
      ...selected.map(p=>h("p",{key:p.id,className:"row"},p.name+" × "+bag[p.id],money(p.price*bag[p.id]),
        h("span",null,button("−",()=>change(p.id,-1)),button("+",()=>change(p.id,1))))),
      total?button("Place demo order · "+money(total),order,"buy"):"Your bag is empty.",
      h("p",{role:"status"},note)),
    h("footer",null,"ShopKart / Demo store · No real payments",button(stats?"Close":"Admin",admin)),
    stats&&h("section",null,h("h2",null,stats.count+" orders · "+money(stats.revenue)),...stats.orders.map(([id,n,t])=>h("p",{key:id},id+" · "+money(n)+" · "+t))))
}
createRoot(document.getElementById("root")).render(h(Shop))
