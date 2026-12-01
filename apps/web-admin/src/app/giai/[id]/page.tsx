import {Platform} from '../../../components/platform';
export default async function League({params}:{params:Promise<{id:string}>}){return <Platform view="league" id={(await params).id}/>;}
