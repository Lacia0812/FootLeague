import {Platform} from '../../../components/platform';
export default async function Match({params}:{params:Promise<{id:string}>}){return <Platform view="match" id={(await params).id}/>;}
