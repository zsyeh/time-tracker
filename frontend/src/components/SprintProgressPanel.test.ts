// @vitest-environment jsdom
import {createApp,h,nextTick,type App} from 'vue'
import {it,expect,afterEach,vi} from 'vitest'
import Panel from './SprintProgressPanel.vue'
const prefs={values:{'timer.goal_plan':{mode:'sprint20',start_date:'2026-11-26'}},set:vi.fn(),flush:vi.fn().mockResolvedValue(undefined)}
vi.mock('../../shared/preferences/store',()=>({useAccountPreferences:()=>prefs}))
vi.mock('../../shared/ui/PreferenceSyncStatus.vue',()=>({default:{render:()=>null}}))
let app:App,host:HTMLDivElement
afterEach(()=>{app?.unmount();host?.remove()})
it('renders subject goals, uncapped actual percentages and bounded accessible bars',async()=>{
 const rows=[['math','数学二',300,400],['major','892专业课',240,200],['english','英语二',111,100],['training','政治',30,20]].map(([subject,label,target,base])=>({subject,label,target_minutes:target,base_minutes:base,actual_minutes:base,extra_minutes:0,remaining_minutes:Math.max(0,Number(target)-Number(base)),completion_percent:Math.round(Number(base)/Number(target)*1000)/10,task:'任务目标'}))
 const progress:any={name:'考研最后20天冲刺',start_date:'2026-11-26',end_date:'2026-12-15',day_index:1,today:{subjects:rows,credited_minutes:620,actual_minutes:720,extra_minutes:0,completion_percent:91,remaining_minutes:61},cumulative:{credited_minutes:620,actual_minutes:720,extra_minutes:0,completion_percent:4.6,completed_days:0}}
 host=document.createElement('div');document.body.append(host);app=createApp({render:()=>h(Panel,{progress,today:'2026-11-26'})});app.mount(host);await nextTick()
 expect(host.textContent).toContain('11小时21分');expect(host.textContent).toContain('133.3%');expect(host.textContent).toContain('227小时')
 const bars=[...host.querySelectorAll('[role=progressbar]')];expect(bars).toHaveLength(6)
 expect(bars.every(b=>Number(b.getAttribute('aria-valuenow'))<=100)).toBe(true)
 expect(host.querySelector('[data-subject=math] dd')?.textContent).toContain('5小时0分')
})

it('renders two-tone base/extra stacked bars and 20-day sprint daily milestone strip',async()=>{
 const rows=[
  {subject:'math',label:'数学二',target_minutes:300,base_minutes:240,actual_minutes:300,extra_minutes:60,remaining_minutes:60,completion_percent:80,task:'真题套卷'},
  {subject:'major',label:'892专业课',target_minutes:240,base_minutes:240,actual_minutes:240,extra_minutes:0,remaining_minutes:0,completion_percent:100,task:'专业课'},
  {subject:'english',label:'英语二',target_minutes:111,base_minutes:80,actual_minutes:110,extra_minutes:30,remaining_minutes:31,completion_percent:72.1,task:'作文'},
  {subject:'training',label:'政治',target_minutes:30,base_minutes:30,actual_minutes:30,extra_minutes:0,remaining_minutes:0,completion_percent:100,task:'选择题'},
 ]
 const progress:any={
  name:'考研最后20天冲刺',start_date:'2026-11-26',end_date:'2026-12-15',days:20,day_index:3,daily_target_minutes:681,
  today:{subjects:rows,credited_minutes:590,actual_minutes:680,extra_minutes:90,completion_percent:86.6,remaining_minutes:91},
  cumulative:{credited_minutes:1952,actual_minutes:2042,extra_minutes:90,completion_percent:14.3,completed_days:2},
 }
 const heatmap:any[]=[
  {date:'2026-11-26',minutes:700,sessions:5,first_start:'07:30',level:4,five_hour_goal:true,is_future:false,is_exam_day:false},
  {date:'2026-11-27',minutes:690,sessions:4,first_start:'08:00',level:4,five_hour_goal:true,is_future:false,is_exam_day:false},
  {date:'2026-11-28',minutes:680,sessions:4,first_start:'07:45',level:4,five_hour_goal:true,is_future:false,is_exam_day:false},
 ]
 host=document.createElement('div');document.body.append(host)
 app=createApp({render:()=>h(Panel,{progress,today:'2026-11-28',heatmap})})
 app.mount(host);await nextTick()

 // Two-tone stacked bars for subjects with extra minutes
 expect(host.querySelector('[data-subject=math] .bar-base')).not.toBeNull()
 expect(host.querySelector('[data-subject=math] .bar-extra')).not.toBeNull()
 expect(host.querySelector('[data-subject=major] .bar-extra')).toBeNull()

 // 20-day daily milestone strip
 const dayCols=host.querySelectorAll('.sprint-day-col')
 expect(dayCols).toHaveLength(20)
 expect(host.querySelectorAll('.sprint-day-col.is-hit')).toHaveLength(2)
 expect(host.querySelector('.sprint-day-col.is-today')?.getAttribute('data-date')).toBe('2026-11-28')
 expect(host.querySelector('.sprint-milestone-strip')?.textContent).toContain('达标 2 / 20 天')
 expect(host.querySelector('.sprint-target-line')?.textContent).toContain('681m')
})
