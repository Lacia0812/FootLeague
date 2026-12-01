import {defineTheme} from '@astryxdesign/core/theme';
import {neutralTheme} from '@astryxdesign/theme-neutral/built';
export const footleagueTheme = defineTheme({name:'footleague',extends:neutralTheme,color:{accent:'#147D42',neutralStyle:'warm',contrast:'standard'},tokens:{
  '--color-background-body':['#F3F7F4','#F3F7F4'],
  '--color-background-surface':['#FFFFFF','#FFFFFF'],
  '--color-background-card':['#FFFFFF','#FFFFFF'],
}});
