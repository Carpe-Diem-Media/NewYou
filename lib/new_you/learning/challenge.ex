defmodule NewYou.Learning.Challenge do
  @moduledoc """
  Builds a bilingual synthetic DEV/TEST course about practical everyday routines.

  The returned course is authoring data for `NewYou.Learning.Course`; this
  module does not persist or publish it.
  """

  alias NewYou.Learning.Course

  @type language :: String.t()

  @module_titles [
    {"Begin with what is here", "Begin met wat reeds hier is"},
    {"Notice what helps", "Let op wat help"},
    {"Make a little room", "Maak 'n bietjie ruimte"},
    {"Plan with care", "Beplan met sorg"},
    {"Put useful things in place", "Sit nuttige dinge reg"},
    {"Keep transitions simple", "Hou oorgange eenvoudig"},
    {"Learn as you go", "Leer soos jy aangaan"},
    {"Connect and share", "Skakel in en deel"},
    {"Adjust for real life", "Pas by die werklike lewe aan"},
    {"Carry forward and celebrate", "Neem saam en vier dit"}
  ]

  @lessons [
    %{
      day: 1,
      title: {"Notice one useful detail", "Let op een nuttige besonderheid"},
      text:
        {"A routine often begins with something already around you: a place, an object, or a familiar time. Noticing it gives you a simple place to begin.",
         "'n Roetine begin dikwels by iets wat reeds naby is: 'n plek, 'n voorwerp of 'n bekende tyd. As jy dit raaksien, het jy 'n eenvoudige beginpunt."},
      action:
        {"Look around the place where one ordinary task happens. Name one detail that could remind you to begin.",
         "Kyk rond waar een gewone taak gebeur. Noem een besonderheid wat jou kan herinner om te begin."},
      layout: "reading",
      extra:
        {:image, "/images/guide/pause.jpg",
         {"A moment to look around", "'n Oomblik om rond te kyk"},
         {"Use this quiet scene as a cue to notice one detail in your own surroundings.",
          "Gebruik hierdie rustige toneel as 'n wenk om een besonderheid in jou eie omgewing raak te sien."}}
    },
    %{
      day: 2,
      title: {"Choose one small starting point", "Kies een klein beginpunt"},
      text:
        {"A large job can feel vague until you name the first visible step. A small starting point makes it easier to decide what to do next.",
         "'n Groot taak kan vaag voel totdat jy die eerste sigbare stap benoem. 'n Klein beginpunt maak dit makliker om te besluit wat volgende kom."},
      action:
        {"Pick one task you have been putting off. Write its first step as an action that takes only a few minutes.",
         "Kies een taak wat jy uitstel. Skryf die eerste stap as iets wat net 'n paar minute neem."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 3,
      title: {"Link a task to a familiar moment", "Koppel 'n taak aan 'n bekende oomblik"},
      text:
        {"A task is easier to remember when it sits beside a moment that already happens. The moment can be as ordinary as arriving home or making a cup of tea.",
         "'n Taak is makliker om te onthou wanneer dit langs 'n oomblik staan wat reeds gebeur. Dit kan so gewoon wees soos om tuis te kom of tee te maak."},
      action:
        {"Choose one small task and name a familiar moment that could come just before it.",
         "Kies een klein taak en noem 'n bekende oomblik wat net voor dit kan kom."},
      layout: "reading",
      extra: nil
    },
    %{
      day: 4,
      title: {"Make the first step clear", "Maak die eerste stap duidelik"},
      text:
        {"Clear steps use an action and a useful detail. “Sort the top shelf for five minutes” is easier to start than “get organised”.",
         "Duidelike stappe noem 'n handeling en 'n nuttige besonderheid. “Orden die boonste rak vir vyf minute” is makliker om te begin as “kry alles reg”."},
      action:
        {"Rewrite one vague task so it names the action and where or when you will begin.",
         "Herskryf een vae taak sodat dit sê wat jy gaan doen en waar of wanneer jy begin."},
      layout: "exercise",
      extra:
        {:quiz, {"Which is a clear first step?", "Watter een is 'n duidelike eerste stap?"},
         {"Choose the option that says what to do and gives a manageable starting point.",
          "Kies die opsie wat sê wat om te doen en 'n haalbare beginpunt gee."},
         [
           {"Get everything sorted", "Kry alles reg"},
           {"Put the letters on the desk into one folder",
            "Sit die briewe op die lessenaar in een lêer"},
           {"Do it later", "Doen dit later"}
         ], 1,
         {"The folder names one action and a clear place to begin. You can make the task smaller if needed.",
          "Die lêer benoem een handeling en 'n duidelike beginplek. Jy kan die taak kleiner maak as dit nodig is."}}
    },
    %{
      day: 5,
      title: {"Notice what feels manageable", "Let op wat haalbaar voel"},
      text:
        {"A useful plan fits the time and attention you have today. Adjusting a step is part of planning, not a reason to judge yourself.",
         "'n Nuttige plan pas by die tyd en aandag wat jy vandag het. Om 'n stap aan te pas, is deel van beplanning en nie 'n rede om jouself te veroordeel nie."},
      action:
        {"Choose one task for today. Decide what a small, finished version of it would look like.",
         "Kies een taak vir vandag. Besluit hoe 'n klein, afgehandelde weergawe daarvan lyk."},
      layout: "exercise",
      extra:
        {:reflection, {"Keep one useful note", "Hou een nuttige nota"},
         {"After trying your small version, jot down what made it feel possible. Keep the note private if you prefer.",
          "Skryf ná jou klein probeerslag neer wat dit haalbaar laat voel het. Jy kan die nota privaat hou."}}
    },
    %{
      day: 6,
      title: {"Break a job into two parts", "Deel 'n taak in twee dele"},
      text:
        {"A short sequence can make a task less tangled. Separate what you can do first from what can wait until later.",
         "'n Kort volgorde kan 'n taak minder deurmekaar maak. Skei wat jy eerste kan doen van wat tot later kan wag."},
      action:
        {"Choose one job and list its first step and a later step. Start with the first only.",
         "Kies een taak en lys die eerste stap en 'n latere stap. Begin net met die eerste."},
      layout: "exercise",
      extra:
        {:table, {"A simple sequence", "'n Eenvoudige volgorde"},
         {"First | Put the papers in one pile\nLater | Decide where each paper belongs\nA smaller first step | Clear one corner of the desk",
          "Eerste | Pak die papiere in een hopie\nLater | Besluit waar elke papier hoort\n'n Kleiner eerste stap | Maak een hoek van die lessenaar skoon"}}
    },
    %{
      day: 7,
      title: {"Pick a reminder that suits you", "Kies 'n herinnering wat jou pas"},
      text:
        {"Reminders work best when they are easy to notice and do not add more work. A visible object, a calendar note, or no reminder at all can be the right choice.",
         "Herinnerings werk die beste wanneer jy dit maklik raaksien en dit nie ekstra werk skep nie. 'n Sigbare voorwerp, 'n kalendernota of geen herinnering kan die regte keuse wees."},
      action:
        {"Choose one reminder for a task you want to remember, or decide that you do not need one.",
         "Kies een herinnering vir 'n taak wat jy wil onthou, of besluit dat jy nie een nodig het nie."},
      layout: "exercise",
      extra:
        {:choice, {"What kind of reminder fits?", "Watter soort herinnering pas?"},
         {"Choose an option that would be simple to notice in your usual day.",
          "Kies iets wat jy maklik in jou gewone dag sal raaksien."},
         [
           {"A note beside something I use", "'n Nota langs iets wat ek gebruik"},
           {"A short calendar entry", "'n Kort kalenderinskrywing"},
           {"I do not need a reminder", "Ek het nie 'n herinnering nodig nie"}
         ]}
    },
    %{
      day: 8,
      title: {"Give everyday items a home", "Gee alledaagse items 'n vaste plek"},
      text:
        {"When a frequently used item has a clear home, putting it away can take less thought. The best place is one that suits how you use it.",
         "Wanneer 'n item wat jy gereeld gebruik 'n vaste plek het, verg dit minder dinkwerk om dit weg te pak. Die beste plek pas by hoe jy dit gebruik."},
      action:
        {"Choose one small item that often gets misplaced. Pick a home for it and try putting it there today.",
         "Kies een klein item wat dikwels wegraak. Gee dit 'n vaste plek en probeer dit vandag daar neersit."},
      layout: "exercise",
      extra:
        {:image, "/images/guide/journal.jpg",
         {"A place for useful things", "'n Plek vir nuttige dinge"},
         {"Think of one everyday object that would be easier to find in a consistent place.",
          "Dink aan een alledaagse voorwerp wat makliker sal wees om te kry as dit altyd op dieselfde plek is."}}
    },
    %{
      day: 9,
      title: {"Set up one helpful cue", "Stel een nuttige wenk reg"},
      text:
        {"A cue is a small sign that points to what comes next. It can be an item set out in advance or a note placed where you will see it.",
         "'n Wenk is 'n klein teken wat wys wat volgende kom. Dit kan 'n item wees wat jy vooraf regsit, of 'n nota op 'n plek waar jy dit sal sien."},
      action:
        {"Set out one harmless item or note that will make tomorrow's first step easier to remember.",
         "Sit een gewone voorwerp of nota reg sodat dit makliker is om môre se eerste stap te onthou."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 10,
      title: {"Keep a routine light", "Hou 'n roetine eenvoudig"},
      text:
        {"A routine does not need many steps to be useful. Keeping only what helps makes it easier to return to after a busy day.",
         "'n Roetine hoef nie baie stappe te hê om nuttig te wees nie. As jy net hou wat help, is dit makliker om ná 'n besige dag daarna terug te keer."},
      action:
        {"Pick one routine and remove a step that does not need to happen every time.",
         "Kies een roetine en haal 'n stap uit wat nie elke keer hoef te gebeur nie."},
      layout: "reading",
      extra:
        {:quiz, {"What keeps a routine workable?", "Wat hou 'n roetine uitvoerbaar?"},
         {"Choose the approach that leaves room for an ordinary busy day.",
          "Kies die benadering wat ruimte laat vir 'n gewone besige dag."},
         [
           {"Add more steps so nothing is missed",
            "Voeg nog stappe by sodat niks vergeet word nie"},
           {"Keep the helpful steps and allow a shorter version",
            "Hou die nuttige stappe en laat ruimte vir 'n korter weergawe"},
           {"Wait for a perfect day", "Wag vir 'n perfekte dag"}
         ], 1,
         {"A shorter version makes it easier to return when the day changes. The routine can still be useful.",
          "'n Korter weergawe maak dit makliker om terug te keer wanneer die dag verander. Die roetine kan steeds nuttig wees."}}
    },
    %{
      day: 11,
      title: {"Group similar tasks", "Groepeer soortgelyke take"},
      text:
        {"Doing similar small tasks together can reduce the number of times you need to switch focus. It is an option, not a rule for every day.",
         "As jy soortgelyke klein take saam doen, hoef jy dalk minder kere van fokus te verander. Dit is 'n keuse en nie 'n reël vir elke dag nie."},
      action:
        {"Find two small tasks that use the same place or tools. If it suits today, do them one after the other.",
         "Soek twee klein take wat dieselfde plek of gereedskap gebruik. As dit vandag pas, doen hulle een ná die ander."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 12,
      title: {"Make a space easier to use", "Maak 'n plek makliker om te gebruik"},
      text:
        {"A space can support a task when the items you need are easy to reach. Start with one small area so the change stays manageable.",
         "'n Plek kan 'n taak makliker maak wanneer die items wat jy nodig het binne bereik is. Begin by 'n klein area sodat die verandering haalbaar bly."},
      action:
        {"Choose one shelf, drawer, or corner. Move one useful item closer to where you use it.",
         "Kies een rak, laai of hoek. Sit een nuttige item nader aan die plek waar jy dit gebruik."},
      layout: "exercise",
      extra:
        {:table, {"A small space reset", "'n Klein regpak van 'n plek"},
         {"Keep nearby | Items used often\nMove elsewhere | Things with a different home\nLeave for later | Anything that needs a larger decision",
          "Hou naby | Items wat jy dikwels gebruik\nSkuif elders heen | Dinge met 'n ander vaste plek\nLos vir later | Enigiets wat 'n groter besluit verg"}}
    },
    %{
      day: 13,
      title: {"Mark one thing as done", "Merk een ding as afgehandel"},
      text:
        {"A small finished task is still finished. Noticing it can help you see what is already moving, even when other tasks remain.",
         "'n Klein taak wat klaar is, is steeds klaar. As jy dit raaksien, sien jy wat reeds vorder, selfs wanneer ander take oorbly."},
      action:
        {"Finish one brief task and mark it in whatever simple way you like: a tick, a note, or a quiet pause.",
         "Voltooi een kort taak en merk dit op 'n eenvoudige manier: met 'n regmerkie, 'n nota of 'n oomblik se stilstaan."},
      layout: "exercise",
      extra:
        {:reflection, {"Name what moved forward", "Noem wat gevorder het"},
         {"Write one sentence about what you completed. You do not need to share it with anyone.",
          "Skryf een sin oor wat jy afgehandel het. Jy hoef dit nie met enigiemand te deel nie."}}
    },
    %{
      day: 14,
      title: {"Leave a little breathing room", "Laat 'n bietjie speling"},
      text:
        {"A plan that fills every minute has no space for a slow start or an unexpected interruption. A little room makes a plan easier to adjust.",
         "'n Plan wat elke minuut vul, laat geen ruimte vir 'n stadige begin of 'n onverwagte onderbreking nie. 'n Bietjie speling maak 'n plan makliker om aan te pas."},
      action:
        {"Look at one short plan for today. Leave a small gap before the next thing you need to do.",
         "Kyk na een kort plan vir vandag. Laat 'n klein gaping voor die volgende ding wat jy moet doen."},
      layout: "reading",
      extra: nil
    },
    %{
      day: 15,
      title: {"Plan only the next step", "Beplan net die volgende stap"},
      text:
        {"You can make progress without planning an entire project. A next step gives you something clear to do while leaving later choices open.",
         "Jy kan vorder sonder om 'n hele projek te beplan. 'n Volgende stap gee jou iets duideliks om te doen en laat latere keuses oop."},
      action:
        {"Choose one ongoing task. Write the next action, then stop planning for now.",
         "Kies een taak wat nog aan die gang is. Skryf die volgende handeling neer en hou vir eers op beplan."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 16,
      title: {"Choose a time cue", "Kies 'n tydwenk"},
      text:
        {"Some tasks fit best after another activity, while others suit a time of day. Try the kind of cue that feels easiest to notice.",
         "Sommige take pas die beste ná 'n ander aktiwiteit, terwyl ander by 'n tyd van die dag pas. Probeer die soort wenk wat jy die maklikste sal raaksien."},
      action:
        {"Pair one small task with a time or activity that already belongs in your day.",
         "Koppel een klein taak aan 'n tyd of aktiwiteit wat reeds deel van jou dag is."},
      layout: "exercise",
      extra:
        {:choice, {"Which cue feels natural?", "Watter wenk voel natuurlik?"},
         {"Pick the kind of cue you would be most likely to notice.",
          "Kies die soort wenk wat jy waarskynlik die maklikste sal raaksien."},
         [
           {"After an activity I already do", "Ná 'n aktiwiteit wat ek reeds doen"},
           {"At a time I usually remember", "Op 'n tyd wat ek gewoonlik onthou"},
           {"I will decide later", "Ek sal later besluit"}
         ]}
    },
    %{
      day: 17,
      title: {"Use a cue, then begin", "Gebruik 'n wenk en begin dan"},
      text:
        {"A cue helps you notice a possible next action; it does not have to control your whole day. You can respond to it in a way that fits the moment.",
         "'n Wenk help jou om 'n moontlike volgende handeling raak te sien; dit hoef nie jou hele dag te beheer nie. Jy kan daarop reageer op 'n manier wat by die oomblik pas."},
      action:
        {"Choose one cue you already encounter. Decide on a small action you might take when you see it.",
         "Kies een wenk wat jy reeds teëkom. Besluit op 'n klein handeling wat jy kan doen wanneer jy dit sien."},
      layout: "reading",
      extra:
        {:quiz, {"What does a cue do?", "Wat doen 'n wenk?"},
         {"Choose the answer that leaves the next choice with you.",
          "Kies die antwoord wat die volgende keuse by jou laat."},
         [
           {"It guarantees a task will be finished", "Dit waarborg dat 'n taak afgehandel word"},
           {"It helps you notice a possible next action",
            "Dit help jou om 'n moontlike volgende handeling raak te sien"},
           {"It means the day must follow a fixed plan",
            "Dit beteken die dag moet 'n vaste plan volg"}
         ], 1,
         {"A cue is a reminder, not a command. You can still adapt your next step to the day you are having.",
          "'n Wenk is 'n herinnering en nie 'n bevel nie. Jy kan steeds jou volgende stap by die dag aanpas."}}
    },
    %{
      day: 18,
      title: {"Keep a simple record", "Hou 'n eenvoudige rekord"},
      text:
        {"A short note can help you remember what you tried without turning the day into a score. Record only what is useful to you.",
         "'n Kort nota kan jou help onthou wat jy probeer het, sonder om die dag in 'n puntetelling te verander. Skryf net neer wat vir jou nuttig is."},
      action:
        {"Write one line about a small change you tried in an everyday routine.",
         "Skryf een reël oor 'n klein verandering wat jy in 'n alledaagse roetine probeer het."},
      layout: "exercise",
      extra:
        {:image, "/images/guide/reflection.jpg",
         {"A quiet place to note an idea", "'n Rustige plek om 'n idee neer te skryf"},
         {"A brief note can be as simple as a few words you want to remember.",
          "'n Kort nota kan net 'n paar woorde wees wat jy wil onthou."}}
    },
    %{
      day: 19,
      title: {"Keep reflection brief", "Hou jou terugblik kort"},
      text:
        {"Reflection is more useful when it helps with a next choice. You do not need a long explanation or a perfect record.",
         "Terugkyk help jou die meeste wanneer dit jou help om 'n volgende keuse te maak. Jy het nie 'n lang verduideliking of 'n perfekte rekord nodig nie."},
      action:
        {"After one ordinary task, pause for a moment and notice what made starting easier.",
         "Staan ná een gewone taak vir 'n oomblik stil en let op wat dit makliker gemaak het om te begin."},
      layout: "exercise",
      extra:
        {:reflection, {"Write one useful sentence", "Skryf een nuttige sin"},
         {"If you want, note one thing you would keep the same next time.",
          "As jy wil, skryf een ding neer wat jy volgende keer dieselfde sal doen."}}
    },
    %{
      day: 20,
      title: {"Protect a small block of time", "Beskerm 'n kort tydjie"},
      text:
        {"Some tasks need a little uninterrupted attention. A short block can be more realistic than waiting for a wide-open afternoon.",
         "Sommige take verg 'n bietjie ononderbroke aandag. 'n Kort tydjie kan meer realisties wees as om vir 'n oop middag te wag."},
      action:
        {"Choose a task and set aside a short, specific time for its first step. Keep the block modest.",
         "Kies 'n taak en maak 'n kort, spesifieke tydjie vir die eerste stap daarvan oop. Hou die tydjie beskeie."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 21,
      title: {"Make a flexible plan", "Maak 'n buigsame plan"},
      text:
        {"A useful plan can include a smaller alternative. That gives you a way to keep moving when your available time changes.",
         "'n Nuttige plan kan 'n kleiner alternatief insluit. So kan jy aanhou wanneer die tyd wat jy beskikbaar het, verander."},
      action:
        {"For one task, name a usual step and a smaller version you could do on a busy day.",
         "Noem vir een taak die gewone stap en 'n kleiner weergawe wat jy op 'n besige dag kan doen."},
      layout: "exercise",
      extra:
        {:table, {"Two workable options", "Twee uitvoerbare keuses"},
         {"Usual option | Sort the whole folder\nShort option | Sort the papers on top\nNext choice | Continue later or leave it there",
          "Gewone keuse | Orden die hele lêer\nKort keuse | Orden die papiere bo-op\nVolgende keuse | Gaan later voort of los dit daar"}}
    },
    %{
      day: 22,
      title: {"Prepare a small task kit", "Maak 'n klein stel vir 'n taak reg"},
      text:
        {"A few items kept together can make a recurring task simpler to begin. Keep only what you use for that task.",
         "As jy die paar nodige items bymekaar hou, is dit makliker om 'n herhalende taak te begin. Hou net wat jy vir daardie taak gebruik."},
      action:
        {"Choose one repeatable task. Put two useful, ordinary items for it in one easy-to-find place.",
         "Kies een taak wat jy herhaal. Bêre twee gewone, nuttige items daarvoor saam op 'n plek waar jy dit maklik kan kry."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 23,
      title: {"Find an easy version for today", "Vind 'n maklike weergawe vir vandag"},
      text:
        {"A routine can have more than one version. Choosing the version that fits today helps you stay flexible without needing to start from scratch.",
         "'n Roetine kan meer as een weergawe hê. As jy die weergawe kies wat vandag pas, bly jy buigsaam sonder om van voor af te begin."},
      action:
        {"Name one task and create a two-minute version that still counts as a useful start.",
         "Noem een taak en maak 'n weergawe van twee minute wat steeds 'n nuttige begin is."},
      layout: "exercise",
      extra:
        {:choice, {"What could make it smaller?", "Hoe kan jy dit kleiner maak?"},
         {"Choose one adjustment that would keep the first step simple.",
          "Kies een aanpassing wat die eerste stap eenvoudig sal hou."},
         [
           {"Do one part only", "Doen net een deel"},
           {"Use fewer items or tools", "Gebruik minder items of gereedskap"},
           {"Move it to a more suitable time", "Skuif dit na 'n beter tyd"}
         ]}
    },
    %{
      day: 24,
      title: {"Adjust a plan when the day shifts", "Pas 'n plan aan wanneer die dag verander"},
      text:
        {"Plans meet real life, where timing and priorities can move. A small adjustment keeps a plan useful without requiring the original version.",
         "Planne kom die werklike lewe teë, waar tye en prioriteite kan skuif. 'n Klein aanpassing hou 'n plan nuttig sonder dat jy die oorspronklike weergawe hoef te volg."},
      action:
        {"Think of one plan that could shift today. Decide what you would keep and what you would move.",
         "Dink aan een plan wat vandag kan skuif. Besluit wat jy sal behou en wat jy sal verskuif."},
      layout: "reading",
      extra:
        {:quiz, {"What is a useful adjustment?", "Wat is 'n nuttige aanpassing?"},
         {"Choose the response that keeps the plan flexible and clear.",
          "Kies die reaksie wat die plan buigsaam en duidelik hou."},
         [
           {"Treat the first plan as the only acceptable one",
            "Behandel die eerste plan as die enigste aanvaarbare een"},
           {"Choose the next manageable step and move the rest",
            "Kies die volgende haalbare stap en skuif die res"},
           {"Add every unfinished task to the same hour",
            "Voeg elke onafgehandelde taak by dieselfde uur"}
         ], 1,
         {"Keeping one manageable step preserves a clear way forward while leaving room to rearrange the rest.",
          "As jy een haalbare stap behou, bly die pad vorentoe duidelik en kan jy die res herrangskik."}}
    },
    %{
      day: 25,
      title: {"Review without starting over", "Kyk terug sonder om van voor af te begin"},
      text:
        {"A review is a chance to keep what helps and change what does not. It does not erase the useful steps you have already tried.",
         "Terugkyk gee jou kans om te hou wat help en te verander wat nie help nie. Dit wis nie die nuttige stappe uit wat jy reeds probeer het nie."},
      action:
        {"Look at one routine you tried this week. Keep one helpful part and change one awkward part.",
         "Kyk na een roetine wat jy hierdie week probeer het. Hou een nuttige deel en verander een ongemaklike deel."},
      layout: "exercise",
      extra:
        {:reflection, {"Name what you want to keep", "Noem wat jy wil behou"},
         {"Write one part that deserves another try. A short phrase is enough.",
          "Skryf een deel neer wat nog 'n probeerslag verdien. 'n Kort frase is genoeg."}}
    },
    %{
      day: 26,
      title: {"Make a first-five-minutes list", "Maak 'n lysie vir die eerste vyf minute"},
      text:
        {"Starting can become simpler when the first few minutes are already clear. Keep the list short enough to use at a glance.",
         "Dit kan makliker wees om te begin wanneer die eerste paar minute reeds duidelik is. Hou die lysie kort genoeg om vinnig te gebruik."},
      action:
        {"For one task, write up to three small actions that fit into its first five minutes.",
         "Skryf vir een taak hoogstens drie klein handelinge neer wat by die eerste vyf minute pas."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 27,
      title: {"Make the next action visible", "Maak die volgende stap duidelik"},
      text:
        {"A visible next action can reduce the effort of remembering where you stopped. Leave a note that makes sense to you and shares no private details.",
         "'n Sigbare volgende handeling kan dit makliker maak om te onthou waar jy opgehou het. Los 'n nota wat vir jou sin maak en geen private besonderhede deel nie."},
      action:
        {"Before pausing a task, leave yourself a short note with its next action.",
         "Los vir jouself 'n kort nota met die volgende handeling voordat jy 'n taak onderbreek."},
      layout: "exercise",
      extra:
        {:image, "/images/guide/class.jpg",
         {"A note that points the way", "'n Nota wat die pad wys"},
         {"A few words can make it easier to pick up a task after a pause.",
          "'n Paar woorde kan dit makliker maak om ná 'n pouse met 'n taak voort te gaan."}}
    },
    %{
      day: 28,
      title: {"Make room for important work", "Maak tyd vir wat saak maak"},
      text:
        {"A small, regular time can help you make room for a task you value. Keep the time flexible enough to fit around the rest of the day.",
         "'n Klein, gereelde tydjie kan ruimte maak vir 'n taak wat vir jou belangrik is. Hou die tyd buigsaam genoeg om by die res van die dag in te pas."},
      action:
        {"Choose one task you want to make room for. Find a short time that could work on an ordinary day.",
         "Kies een taak waarvoor jy ruimte wil maak. Vind 'n kort tydjie wat op 'n gewone dag kan werk."},
      layout: "exercise",
      extra:
        {:reflection, {"Check that the time fits", "Maak seker die tyd pas"},
         {"Ask whether this time leaves room for your other responsibilities. Adjust it if needed.",
          "Vra of hierdie tyd ruimte laat vir jou ander verantwoordelikhede. Pas dit aan as dit nodig is."}}
    },
    %{
      day: 29,
      title: {"Choose what can wait", "Besluit wat kan wag"},
      text:
        {"When several tasks compete for attention, naming what can wait can make the next choice clearer. Not every task needs to happen now.",
         "Wanneer verskeie take om aandag meeding, kan dit die volgende keuse duideliker maak as jy noem wat kan wag. Nie elke taak hoef nou te gebeur nie."},
      action:
        {"List two ordinary tasks. Mark one to do next and one that can stay on the list for later.",
         "Lys twee gewone take. Merk een om volgende te doen en een wat later op die lys kan bly."},
      layout: "exercise",
      extra:
        {:table, {"A simple priority check", "'n Eenvoudige prioriteitskontrole"},
         {"Do next | One small task with a clear first step\nCan wait | A task with no immediate deadline\nRecheck | Anything that depends on another person or event",
          "Doen volgende | Een klein taak met 'n duidelike eerste stap\nKan wag | 'n Taak sonder 'n onmiddellike sperdatum\nKyk weer | Enigiets wat van iemand anders of 'n gebeurtenis afhang"}}
    },
    %{
      day: 30,
      title: {"Make a plan you can see", "Maak 'n plan wat jy kan sien"},
      text:
        {"A short visible list can hold a few next steps without asking you to remember every detail. Use only the format that feels easy to revisit.",
         "'n Kort, sigbare lys kan 'n paar volgende stappe bêre sonder dat jy elke besonderheid hoef te onthou. Gebruik net 'n formaat waarna jy maklik terugkeer."},
      action:
        {"Write down the next three small actions for one part of your day. Leave the rest off the list.",
         "Skryf die volgende drie klein handelinge vir een deel van jou dag neer. Los die res van die lys af."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 31,
      title: {"Make a task specific", "Maak 'n taak spesifiek"},
      text:
        {"A specific task names an action you can picture. It can also name a stopping point so you know when that small piece is finished.",
         "'n Spesifieke taak benoem 'n handeling wat jy jou kan voorstel. Dit kan ook 'n eindpunt noem sodat jy weet wanneer daardie klein deel klaar is."},
      action:
        {"Change one broad task into a specific action with a clear stopping point.",
         "Verander een breë taak in 'n spesifieke handeling met 'n duidelike eindpunt."},
      layout: "exercise",
      extra:
        {:quiz,
         {"Which task is easiest to picture?",
          "Watter taak is die maklikste om jou voor te stel?"},
         {"Choose the task with an action and a clear finish.",
          "Kies die taak met 'n handeling en 'n duidelike einde."},
         [
           {"Work on the room", "Werk aan die kamer"},
           {"Put the books on the lower shelf", "Sit die boeke op die onderste rak"},
           {"Make everything better", "Maak alles beter"}
         ], 1,
         {"Putting the books on one shelf names both the action and its stopping point.",
          "Om die boeke op een rak te sit, benoem die handeling en die eindpunt."}}
    },
    %{
      day: 32,
      title: {"Ask a clear everyday question", "Vra 'n duidelike alledaagse vraag"},
      text:
        {"A practical question can help you get the information needed for a shared task. Keep it brief and say what decision you are trying to make.",
         "'n Praktiese vraag kan jou help om die nodige inligting vir 'n gedeelde taak te kry. Hou dit kort en sê watter besluit jy probeer neem."},
      action:
        {"Write one clear question about an ordinary shared plan, such as when or where to meet.",
         "Skryf een duidelike vraag oor 'n gewone gedeelde plan, soos wanneer of waar om te ontmoet."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 33,
      title: {"Make a request easy to answer", "Maak 'n versoek maklik om te beantwoord"},
      text:
        {"A clear request names one thing and gives the other person room to answer. You can offer an option without assuming they can take it on.",
         "'n Duidelike versoek noem een ding en laat die ander persoon toe om te antwoord. Jy kan 'n keuse gee sonder om aan te neem dat hulle dit kan doen."},
      action:
        {"Draft a short, low-pressure request for help with an ordinary task. Include an easy way to say no or suggest another time.",
         "Skryf 'n kort, drukvrye versoek om hulp met 'n gewone taak. Maak dit maklik om nee te sê of 'n ander tyd voor te stel."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 34,
      title: {"Share a task with clear edges", "Deel 'n taak met duidelike grense"},
      text:
        {"Shared tasks are easier to coordinate when each part has a clear owner and a simple finish. Agree on what is being shared before beginning.",
         "Gedeelde take is makliker om te reël wanneer elke deel 'n duidelike eienaar en 'n eenvoudige eindpunt het. Kom ooreen oor wat gedeel word voordat julle begin."},
      action:
        {"Choose one ordinary task that could be shared. Name one part you could ask someone else to take, if they are willing.",
         "Kies een gewone taak wat gedeel kan word. Noem een deel wat jy iemand anders kan vra om te doen, as hulle bereid is."},
      layout: "exercise",
      extra:
        {:choice, {"What would make the hand-off clear?", "Wat sal die oordrag duidelik maak?"},
         {"Pick one detail that would help both people know what happens next.",
          "Kies een besonderheid wat albei mense sal help weet wat volgende gebeur."},
         [
           {"Name the part and when it is needed", "Noem die deel en wanneer dit nodig is"},
           {"Agree on where the finished item goes", "Kom ooreen waar die afgehandelde item kom"},
           {"Keep the task with me for now", "Hou die taak voorlopig by my"}
         ]}
    },
    %{
      day: 35,
      title: {"Make room for another perspective", "Maak ruimte vir 'n ander perspektief"},
      text:
        {"Someone else may see a simpler way to organise a shared task. Listening does not mean you have to use every suggestion.",
         "Iemand anders sien dalk 'n eenvoudiger manier om 'n gedeelde taak te orden. Om te luister, beteken nie dat jy elke voorstel hoef te gebruik nie."},
      action:
        {"Ask one person involved in an ordinary plan what would make their part clearer. Listen and choose what is useful.",
         "Vra een persoon wat by 'n gewone plan betrokke is wat hul deel duideliker sal maak. Luister en kies wat nuttig is."},
      layout: "reading",
      extra:
        {:image, "/images/guide/conversation.jpg",
         {"A conversation can clarify a plan", "'n Gesprek kan 'n plan duideliker maak"},
         {"A short check-in can help people understand the same next step.",
          "'n Kort gesprek kan mense help om dieselfde volgende stap te verstaan."}}
    },
    %{
      day: 36,
      title: {"Notice helpful support", "Let op nuttige ondersteuning"},
      text:
        {"Support can be practical: sharing a reminder, clearing a space, or helping with one part. It can also be useful to do a task on your own.",
         "Ondersteuning kan prakties wees: om 'n herinnering te deel, 'n plek reg te maak of met een deel te help. Dit kan ook nuttig wees om 'n taak alleen te doen."},
      action:
        {"Think of one everyday task. Name whether help, a tool, or doing it alone would make its next step clearer.",
         "Dink aan een alledaagse taak. Besluit of dit sal help om iemand te vra, 'n hulpmiddel te gebruik of dit self aan te pak."},
      layout: "exercise",
      extra:
        {:reflection, {"Keep the useful kind of help", "Hou die soort hulp wat nuttig is"},
         {"If support helped, note the practical detail you would ask for again. If not, notice what worked on your own.",
          "As ondersteuning gehelp het, skryf neer watter praktiese hulp jy weer sal vra. Indien nie, let op wat jy self reggekry het."}}
    },
    %{
      day: 37,
      title: {"Make a shared routine simple", "Hou 'n gedeelde roetine eenvoudig"},
      text:
        {"A shared routine works better when everyone can see the next step and the hand-off. A short agreement is often enough to start.",
         "'n Gedeelde roetine werk beter wanneer almal die volgende stap en oordrag kan sien. 'n Kort ooreenkoms is dikwels genoeg om te begin."},
      action:
        {"Choose a small shared task. Write down who will do the first part and what shows that it is finished.",
         "Kies 'n klein gedeelde taak. Skryf neer wie die eerste deel doen en waaraan julle sal sien dat dit klaar is."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 38,
      title: {"Choose a useful hand-off", "Kies 'n nuttige oordrag"},
      text:
        {"A clear hand-off tells the next person what is ready and what is still needed. It should be short enough to remember.",
         "'n Duidelike oordrag sê vir die volgende persoon wat gereed is en wat nog nodig is. Dit behoort kort genoeg te wees om te onthou."},
      action:
        {"For one shared task, practise a one-sentence hand-off that names what is done and what comes next.",
         "Skryf vir een gedeelde taak 'n kort oordrag: wat is klaar, en wat moet volgende gebeur?"},
      layout: "exercise",
      extra:
        {:quiz, {"What helps a hand-off?", "Wat help met 'n oordrag?"},
         {"Pick the message that gives the next person a useful starting point.",
          "Kies die boodskap wat die volgende persoon 'n nuttige beginpunt gee."},
         [
           {"It is all taken care of", "Alles is uitgesorteer"},
           {"The list is sorted; please put it in the blue folder",
            "Die lys is georden; sit dit asseblief in die blou lêer"},
           {"You know what to do", "Jy weet wat om te doen"}
         ], 1,
         {"The message names what is ready and the next action, so the hand-off is easier to follow.",
          "Die boodskap noem wat gereed is en die volgende handeling, sodat die oordrag makliker is om te volg."}}
    },
    %{
      day: 39,
      title: {"Decide whether to ask or act", "Besluit of jy vra of optree"},
      text:
        {"A task may need your next action, another person's input, or both. Naming what is missing can prevent unnecessary back-and-forth.",
         "'n Taak kan jou volgende handeling, iemand anders se insette of albei nodig hê. As jy benoem wat ontbreek, kan dit onnodige heen-en-weer voorkom."},
      action:
        {"Pick one task. Decide whether its next step is to do, ask, or wait for something specific.",
         "Kies een taak. Besluit of die volgende stap is om iets te doen, te vra of vir iets spesifieks te wag."},
      layout: "exercise",
      extra:
        {:table, {"Find the next kind of step", "Vind die volgende soort stap"},
         {"Do | The next action is clear and yours to take\nAsk | One detail from another person is needed\nWait | A named event or response must happen first",
          "Doen | Die volgende handeling is duidelik en jy kan dit uitvoer\nVra | Jy het een besonderheid van iemand anders nodig\nWag | 'n Benoemde gebeurtenis of antwoord moet eers gebeur"}}
    },
    %{
      day: 40,
      title: {"Make shared reminders considerate", "Maak gedeelde herinnerings bedagsaam"},
      text:
        {"A reminder is easier to accept when everyone agrees on what it is for and where it will appear. Keep shared notes brief and appropriate for the space.",
         "'n Herinnering is makliker om te aanvaar wanneer almal saamstem waaroor dit gaan en waar dit sal verskyn. Hou gedeelde notas kort en gepas vir die plek."},
      action:
        {"If you share a task with someone, agree on one neutral reminder and where it belongs before setting it up.",
         "As jy 'n taak met iemand deel, kom vooraf ooreen oor een neutrale herinnering en waar dit hoort."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 41,
      title: {"Choose what to keep private", "Kies wat jy privaat hou"},
      text:
        {"A learning note can stay simple and private. You decide what is useful to write down and what you would rather leave unwritten.",
         "'n Leernota kan eenvoudig en privaat bly. Jy besluit wat nuttig is om neer te skryf en wat jy eerder ongeskryf wil laat."},
      action:
        {"Choose one ordinary detail that is useful to remember. Write only the part you are comfortable keeping.",
         "Kies een gewone besonderheid wat nuttig is om te onthou. Skryf net die deel neer wat jy gemaklik voel om te hou."},
      layout: "exercise",
      extra:
        {:choice, {"How would you like to keep the note?", "Hoe wil jy die nota hou?"},
         {"Choose a simple option that respects your preference for privacy.",
          "Kies 'n eenvoudige opsie wat jou voorkeur vir privaatheid respekteer."},
         [
           {"Keep it in a private place", "Hou dit op 'n privaat plek"},
           {"Use a few words without extra detail",
            "Gebruik 'n paar woorde sonder ekstra besonderhede"},
           {"Do not keep a note", "Hou nie 'n nota nie"}
         ]}
    },
    %{
      day: 42,
      title: {"Restart with the next small step", "Begin weer met die volgende klein stap"},
      text:
        {"A missed day or interruption does not remove what you have learned. You can return by choosing one step that fits now.",
         "'n Oorgeslane dag of onderbreking wis nie uit wat jy geleer het nie. Jy kan terugkeer deur een stap te kies wat nou pas."},
      action:
        {"Think of a routine that was interrupted. Choose one easy action that would help you return to it.",
         "Dink aan 'n roetine wat onderbreek is. Kies een maklike handeling wat jou sal help om daarna terug te keer."},
      layout: "reading",
      extra: nil
    },
    %{
      day: 43,
      title: {"Learn from a change of plan", "Leer uit 'n plan wat verander"},
      text:
        {"When a plan changes, you can notice what still worked and what needed to move. That information can help shape a more flexible next try.",
         "Wanneer 'n plan verander, kan jy raaksien wat steeds gewerk het en wat moes skuif. Dit kan jou help om die volgende probeerslag buigsamer te maak."},
      action:
        {"Recall one ordinary change of plan. Name one part you adapted well and one adjustment you might make next time.",
         "Dink aan een gewone plan wat verander het. Noem een deel wat jy goed aangepas het en een aanpassing vir volgende keer."},
      layout: "exercise",
      extra:
        {:reflection, {"Keep the lesson, not the pressure", "Hou die les, nie die druk nie"},
         {"Write one practical lesson from the change. Leave out any details you do not want to record.",
          "Skryf een praktiese les uit die verandering neer. Los enige besonderhede uit wat jy nie wil opteken nie."}}
    },
    %{
      day: 44,
      title: {"Choose a kind restart", "Kies 'n vriendelike begin"},
      text:
        {"A restart can be small and ordinary. Pick a step that fits the day you have rather than waiting until everything feels settled.",
         "Om weer te begin, kan klein en gewoon wees. Kies 'n stap wat by vandag pas eerder as om te wag totdat alles rustig voel."},
      action:
        {"Choose one task that has been paused. Do its first two minutes, then decide whether to continue.",
         "Kies een taak wat stilgestaan het. Doen die eerste twee minute en besluit dan of jy wil voortgaan."},
      layout: "exercise",
      extra:
        {:quiz, {"What is a kind restart?", "Wat is 'n vriendelike begin?"},
         {"Choose the option that makes returning possible without demanding perfection.",
          "Kies die opsie wat terugkeer moontlik maak sonder om perfeksie te eis."},
         [
           {"Wait until every task is finished", "Wag totdat elke taak klaar is"},
           {"Pick one small step that fits the time available",
            "Kies een klein stap wat by die beskikbare tyd pas"},
           {"Treat the pause as losing all progress",
            "Behandel die pouse asof alle vordering verlore is"}
         ], 1,
         {"A small step lets you return to the task while keeping the rest of the day realistic.",
          "'n Klein stap laat jou na die taak terugkeer en hou die res van die dag realisties."}}
    },
    %{
      day: 45,
      title: {"Keep, change, or leave it", "Hou, verander of los dit"},
      text:
        {"Not every idea needs to become a permanent routine. You can keep what helps, change what feels awkward, and leave the rest.",
         "Nie elke idee hoef 'n vaste roetine te word nie. Jy kan hou wat help, verander wat ongemaklik voel en die res los."},
      action:
        {"Review one small practice. Choose whether to keep it, make one change, or leave it for now.",
         "Kyk na een klein praktyk. Besluit of jy dit wil hou, een verandering wil maak of dit vir eers wil los."},
      layout: "exercise",
      extra:
        {:table, {"A simple review", "'n Eenvoudige terugblik"},
         {"Keep | It fits and makes a task easier\nChange | One part could be simpler\nLeave | It does not need a place in the routine",
          "Hou | Dit pas en maak 'n taak makliker\nVerander | Een deel kan eenvoudiger wees\nLos | Dit hoef nie deel van die roetine te wees nie"}}
    },
    %{
      day: 46,
      title: {"Name what you have learned", "Noem wat jy geleer het"},
      text:
        {"The useful part of a challenge can be a small discovery about how you prefer to plan, begin, or organise. A simple note can help you carry it forward.",
         "Die nuttige deel van 'n uitdaging kan 'n klein ontdekking wees oor hoe jy verkies om te beplan, te begin of te orden. 'n Eenvoudige nota kan jou help om dit saam te neem."},
      action:
        {"Finish this sentence in your own words: “A small step that suits me is…”",
         "Voltooi hierdie sin in jou eie woorde: “'n Klein stap wat my pas, is…”"},
      layout: "exercise",
      extra:
        {:reflection, {"Keep a note for later", "Hou 'n nota vir later"},
         {"Write one idea from the last few weeks that you might want to try again.",
          "Skryf een idee uit die afgelope paar weke neer wat jy weer wil probeer."}}
    },
    %{
      day: 47,
      title: {"Choose a direction for next week", "Kies 'n rigting vir volgende week"},
      text:
        {"A direction is a light guide, not a strict schedule. It can help you choose one useful focus while leaving space for the rest of life.",
         "'n Rigting is 'n ligte riglyn en nie 'n streng skedule nie. Dit kan jou help om een nuttige fokus te kies en steeds ruimte vir die res van die lewe te laat."},
      action:
        {"Choose one everyday routine you would like to give a little attention next week.",
         "Kies een alledaagse roetine waaraan jy volgende week 'n bietjie aandag wil gee."},
      layout: "exercise",
      extra:
        {:choice, {"What will you focus on?", "Waarop sal jy fokus?"},
         {"Choose one area that would make an ordinary day a little easier to organise.",
          "Kies een gebied wat 'n gewone dag makliker sal maak om te orden."},
         [
           {"A clear place for useful items", "'n Vaste plek vir nuttige items"},
           {"A shorter list of next steps", "'n Korter lys van volgende stappe"},
           {"A reminder that fits my day", "'n Herinnering wat by my dag pas"}
         ]}
    },
    %{
      day: 48,
      title: {"Make a small carry-forward list", "Maak 'n kort lysie om saam te neem"},
      text:
        {"A short list can help you carry useful ideas into another week. Choose actions you can picture, not broad goals you have to interpret.",
         "'n Kort lysie kan jou help om nuttige idees na 'n volgende week saam te neem. Kies handelinge wat jy jou kan voorstel, nie breë doelwitte wat jy moet uitlê nie."},
      action:
        {"Write up to three small actions you may want to repeat. Keep the list somewhere you can find it.",
         "Skryf hoogstens drie klein handelinge neer wat jy weer wil doen. Hou die lys op 'n plek waar jy dit kan kry."},
      layout: "exercise",
      extra: nil
    },
    %{
      day: 49,
      title: {"Choose your next useful step", "Kies jou volgende nuttige stap"},
      text:
        {"You do not need a complete plan to continue learning. One clear next step is enough to give the coming days a direction.",
         "Jy het nie 'n volledige plan nodig om aan te hou leer nie. Een duidelike volgende stap is genoeg om die komende dae rigting te gee."},
      action:
        {"Choose one small action to try next. Make it clear enough that you will know where to begin.",
         "Kies een klein handeling om volgende te probeer. Maak dit duidelik genoeg dat jy sal weet waar om te begin."},
      layout: "exercise",
      extra:
        {:quiz, {"What is enough for a next step?", "Wat is genoeg vir 'n volgende stap?"},
         {"Choose an answer that leaves room to learn and adjust.",
          "Kies 'n antwoord wat ruimte laat om te leer en aan te pas."},
         [
           {"A complete plan for every day", "'n Volledige plan vir elke dag"},
           {"One clear action you can try next",
            "Een duidelike handeling wat jy volgende kan probeer"},
           {"A promise to never change the routine",
            "'n Belofte om nooit die roetine te verander nie"}
         ], 1,
         {"One clear action gives you a starting point. You can learn from it and adjust as you go.",
          "Een duidelike handeling gee jou 'n beginpunt. Jy kan daaruit leer en aanpas soos jy aangaan."}}
    },
    %{
      day: 50,
      title: {"Celebrate a useful discovery", "Vier 'n nuttige ontdekking"},
      text:
        {"Fifty days can hold many small experiments, choices, and restarts. There is no single right result; what matters is what you choose to carry forward.",
         "Vyftig dae kan baie klein probeerslae, keuses en kere om weer te begin bevat. Daar is nie net een regte resultaat nie; wat saak maak, is wat jy kies om saam te neem."},
      action:
        {"Name one useful idea from the challenge and choose one small way to use it in the days ahead.",
         "Noem een nuttige idee uit die uitdaging en kies een klein manier om dit in die komende dae te gebruik."},
      layout: "exercise",
      extra:
        {:reflection, {"Celebrate what you chose", "Vier wat jy gekies het"},
         {"Pause to recognise the practical idea you want to keep. Your next step can stay small.",
          "Staan stil by die praktiese idee wat jy wil behou. Jou volgende stap kan klein bly."}}
    }
  ]

  @doc "Builds a fresh, scheduled 50-day challenge in English or Afrikaans."
  @spec course(language()) :: map()
  def course(language) when language in ["en", "af"] do
    summary =
      localize(
        {"A synthetic DEV/TEST learning demo with 50 short activities for noticing, planning, organising, trying, and celebrating everyday routines. No real personal information is needed.",
         "'n Sintetiese DEV/TEST-leer-demo met 50 kort aktiwiteite om alledaagse roetines raak te sien, te beplan, te orden, uit te probeer en te vier. Jy hoef geen werklike persoonlike inligting te gee nie."},
        language
      )

    Course.new()
    |> Map.merge(%{
      "title" => "Nuwe Jy 50-dae uitdaging",
      "summary" => summary,
      "cover" => "/images/guide/hills.jpg",
      "mode" => "scheduled",
      "duration" => 50,
      "certificate" => true,
      "modules" => build_modules(language)
    })
  end

  defp build_modules(language) do
    @module_titles
    |> Enum.zip(Enum.chunk_every(@lessons, 5))
    |> Enum.map(fn {title, lesson_specs} ->
      %{
        "id" => Course.id(),
        "title" => localize(title, language),
        "lessons" => Enum.map(lesson_specs, &build_lesson(&1, language))
      }
    end)
  end

  defp build_lesson(spec, language) do
    title = localize(spec.title, language)

    %{
      "id" => Course.id(),
      "title" => title,
      "day" => spec.day,
      "layout" => spec.layout,
      "topics" => [
        %{
          "id" => Course.id(),
          "title" => title,
          "blocks" =>
            [
              block(
                "text",
                localize({"A useful idea", "'n Nuttige idee"}, language),
                localize(spec.text, language)
              ),
              block(
                "action",
                localize({"Try this today", "Probeer dit vandag"}, language),
                localize(spec.action, language)
              )
            ] ++ extra_blocks(spec.extra, language)
        }
      ]
    }
  end

  defp extra_blocks(nil, _language), do: []

  defp extra_blocks({:image, url, title, body}, language) do
    [block("image", localize(title, language), localize(body, language), url)]
  end

  defp extra_blocks({:table, title, body}, language) do
    [block("table", localize(title, language), localize(body, language))]
  end

  defp extra_blocks({:reflection, title, body}, language) do
    [block("reflection", localize(title, language), localize(body, language))]
  end

  defp extra_blocks({:choice, title, body, options}, language) do
    [
      block("choice", localize(title, language), localize(body, language))
      |> Map.put("options", Enum.map(options, &localize(&1, language)))
    ]
  end

  defp extra_blocks({:quiz, title, body, options, answer, feedback}, language) do
    [
      block("quiz", localize(title, language), localize(body, language))
      |> Map.put("options", Enum.map(options, &localize(&1, language)))
      |> Map.put("answer", answer)
      |> Map.put("feedback", localize(feedback, language))
    ]
  end

  defp block(type, title, body, url \\ "") do
    Course.block(type)
    |> Map.merge(%{"title" => title, "body" => body, "url" => url})
  end

  defp localize({english, _afrikaans}, "en"), do: english
  defp localize({_english, afrikaans}, "af"), do: afrikaans
end
