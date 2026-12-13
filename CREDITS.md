# 声音来源

全部环境音取自开源项目 Moodist（github.com/remvze/moodist，代码 MIT）的 public/sounds，
原素材多来自 Pixabay / Freesound 等免费素材站。上架前请逐个核对原始授权。

处理：统一响度约 -20 LUFS，首尾 3 秒交叉淡化做成无缝循环，AAC 96 kbps 立体声。
- rain ← rain/light-rain　thunder ← rain/thunder + heavy-rain 混合
- waves ← nature/waves　stream ← nature/river　fire ← nature/campfire　wind ← nature/wind-in-trees
- crickets ← animals/crickets　birds ← animals/birds
- cafe ← places/cafe　train ← transport/inside-a-train　fan ← things/ceiling-fan
- white/pink/brown-noise ← ffmpeg 生成 60 秒噪声（无版权问题）
- tent ← rain/rain-on-tent　seagulls ← animals/seagulls　cat ← animals/cat-purring　bowl ← things/singing-bowl（v4 新增）

v5 新增 70 个（文件名 ← Moodist 路径）：
- heavy-rain（大雨）← rain/heavy-rain
- car-rain（雨打车顶）← rain/rain-on-car-roof
- leaf-rain（雨打树叶）← rain/rain-on-leaves
- umbrella（雨打伞）← rain/rain-on-umbrella
- window-rain（雨打窗户）← rain/rain-on-window
- breeze（微风）← nature/wind
- gale（呼啸狂风）← nature/howling-wind
- droplets（水滴）← nature/droplets
- waterfall（瀑布）← nature/waterfall
- jungle（热带丛林）← nature/jungle
- snow（踩雪）← nature/walk-in-snow
- gravel（踩碎石）← nature/walk-on-gravel
- leaves（踩落叶）← nature/walk-on-leaves
- owl（猫头鹰）← animals/owl
- frog（青蛙）← animals/frog
- whale（鲸鱼）← animals/whale
- woodpecker（啄木鸟）← animals/woodpecker
- beehive（蜜蜂）← animals/beehive
- crows（乌鸦）← animals/crows
- wolf（狼嚎）← animals/wolf
- horse（马蹄）← animals/horse-gallop
- sheep（羊）← animals/sheep
- cows（牛）← animals/cows
- chickens（鸡）← animals/chickens
- dog（狗叫）← animals/dog-barking
- library（图书馆）← places/library
- office（办公室）← places/office
- temple（寺庙）← places/temple
- church（教堂）← places/church
- village（夜晚村庄）← places/night-village
- underwater（水下）← places/underwater
- restaurant（餐厅）← places/restaurant
- bar（热闹酒吧）← places/crowded-bar
- supermarket（超市）← places/supermarket
- laundry（洗衣房）← places/laundry-room
- lab（实验室）← places/laboratory
- airport（机场）← places/airport
- subway（地铁站）← places/subway-station
- carousel（旋转木马）← places/carousel
- construction（工地）← places/construction-site
- clock（老时钟）← things/clock
- chimes（风铃）← things/wind-chimes
- keyboard（键盘）← things/keyboard
- typewriter（打字机）← things/typewriter
- paper（翻书页）← things/paper
- vinyl（黑胶唱片）← things/vinyl-effect
- kettle（烧水）← things/boiling-water
- bubbles（气泡）← things/bubbles
- dryer（烘干机）← things/dryer
- washer（洗衣机）← things/washing-machine
- wipers（雨刮）← things/windshield-wipers
- radio（收音机调频）← things/tuning-radio
- projector（幻灯机）← things/slide-projector
- morse（摩斯电码）← things/morse-code
- airplane（飞机机舱）← transport/airplane
- rowing（划船）← transport/rowing-boat
- sailboat（帆船）← transport/sailboat
- submarine（潜水艇）← transport/submarine
- train-pass（火车经过）← transport/train
- street（繁忙街道）← urban/busy-street
- highway（公路）← urban/highway
- road（路边）← urban/road
- traffic（车流）← urban/traffic
- crowd（人群）← urban/crowd
- fireworks（烟花）← urban/fireworks
- alpha（α 放松）← binaural/binaural-alpha
- theta（θ 冥想）← binaural/binaural-theta
- delta（δ 深睡）← binaural/binaural-delta
- beta（β 专注）← binaural/binaural-beta
- gamma（γ 清醒）← binaural/binaural-gamma

双耳节拍为 Moodist 自带 wav（合成音，无版权问题）。短于 12 秒的素材未做交叉淡化，直接循环。
