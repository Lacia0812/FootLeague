import {Platform} from '../../../../../components/platform';
export default async function Page({params}:{params:Promise<{id:string;fixture:string}>}){
 const {id,fixture}=await params;
 return <Platform view="center" id={id} fixtureId={fixture}/>;
}
