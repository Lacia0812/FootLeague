export class ApiFailure extends Error {
  constructor(message:string,public fields:Record<string,string>={},public status=0){super(message);}
}
export async function api<T>(path:string,body?:unknown):Promise<T>{
  const token=typeof window==='undefined'?null:sessionStorage.getItem('footleague-session');
  const r=await fetch('/api'+path,{method:body===undefined?'GET':'POST',cache:'no-store',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:body===undefined?undefined:JSON.stringify(body)});
  const text=await r.text();const value=text?JSON.parse(text):null;
  if(!r.ok){const fields:Record<string,string>={};for(const [key,messages] of Object.entries(value?.errors??{}))fields[key]=Array.isArray(messages)?messages.join(' '):String(messages);
    throw new ApiFailure(r.status===401?'Vui lòng đăng nhập lại.':r.status===403?'Bạn không có quyền thực hiện thao tác này.':r.status===404?'Không tìm thấy giải hoặc nội dung chưa được công bố.':value?.title??'Không thể lưu. Hãy thử lại.',fields,r.status);}
  return value as T;
}
export const format=(code:string)=>({DOUBLE_ROUND_ROBIN:'Vòng tròn hai lượt',KNOCKOUT:'Loại trực tiếp',GROUP_KNOCKOUT:'Vòng bảng + loại trực tiếp'}[code]??code);
export const status=(code:string)=>({ONGOING:'Đang diễn ra',UPCOMING:'Sắp khởi tranh',FINISHED:'Đã kết thúc',PUBLISHED:'Đã công bố',DRAFT:'Nháp',PENDING:'Chờ duyệt',APPROVED:'Đã duyệt',REJECTED:'Đã từ chối'}[code]??code);
export const day=(value:string)=>new Date(value.length===10?value+'T12:00:00+07:00':value).toLocaleDateString('vi-VN',{timeZone:'Asia/Ho_Chi_Minh'});
export const when=(value:string|null)=>value?new Date(value).toLocaleString('vi-VN',{timeZone:'Asia/Ho_Chi_Minh',hour:'2-digit',minute:'2-digit',day:'2-digit',month:'2-digit'}):'Chờ xếp giờ';
