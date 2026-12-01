import {Platform} from '../../../../components/platform';
export default async function Manage({params}:{params:Promise<{id:string}>}){return <Platform view="manage" id={(await params).id}/>;}
