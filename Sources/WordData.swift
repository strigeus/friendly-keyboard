import Foundation

/// Everyday words in rough frequency order. The system dictionaries know which words exist, but rank rare ones too high,
/// especially in Swedish; these lists keep ordinary words first.
enum WordData {
    static let swedish = """
    och i att det som en på är av för med jag den till inte har de ett om var men så man han vi du kan nu när ska från eller hon mig sig där bara vad vara här då \
    skulle hade alla mycket min dig kommer efter mer andra blir får dem in sin varit något ut lite honom kunde bra upp måste ha år bli vill sedan två över gör ta samma \
    någon mot hur också göra få gå finns allt under tror nej ja första mitt ser blev gick aldrig hela sitt dag gång din igen även väl än idag hos ner denna detta dessa \
    vid utan genom mellan säger säga sade sa tycker tänkte vet veta se såg kom fick gjorde gjort bättre bäst många några ingen inget inga sina mina dina vår vårt våra ert \
    era deras hans hennes dess eftersom därför varför vem vilken vilket vilka alltid ofta ibland kanske nog ju redan fortfarande snart senare tidigare just precis helt \
    ganska väldigt verkligen faktiskt egentligen naturligtvis självklart säkert troligen möjligt viktigt viktig stor stort stora liten litet små god gott goda ny nytt nya \
    gammal gammalt gamla lång långt långa kort korta hög högt höga låg lågt rätt fel svårt svår lätt enkelt enkel bort borta hem hemma ute inne uppe nere tillbaka fram \
    framåt bakom framför bredvid tillsammans själv själva egen eget egna annan annat ena båda flera fler flesta mest minst mindre färre tre fyra fem sex sju åtta nio tio \
    hundra tusen tid tiden tider dagen dagar dagarna morgon morgonen imorgon igår ikväll kväll kvällen natt natten vecka veckan veckor månad månaden månader året åren timme \
    timmar minut minuter sekund måndag tisdag onsdag torsdag fredag lördag söndag januari februari mars april maj juni juli augusti september oktober november december \
    människa människor barn barnen man kvinna kvinnor män folk vän vänner familj familjen mamma pappa bror syster son dotter läkare läkaren sjukhuset sjukhus hjälp hjälpa \
    hjälper hjälpt hjälpte hjälpmedel hej hejdå tack snälla förlåt ursäkta välkommen vänligen hälsningar hälsning mvh okej ok jobb jobbet jobba jobbar jobbade arbete \
    arbeta arbetar arbetade skola skolan hus huset rum rummet dörr dörren bord stol säng sängen bil bilen buss tåg tåget väg vägen stad staden land landet världen sverige \
    svenska engelska stockholm göteborg malmö mat maten äta äter åt dricka dricker vatten vattnet kaffe te mjölk bröd frukost lunch middag sova sover sov vakna vaknar \
    vaknade gärna hoppas hoppades önskar tänka tänker tänkt tro trodde trott tycka tyckte tyckt känna känner kände känns kändes minns glömma glömt glömde förstå förstår \
    förstod fråga frågar frågade frågan frågor svara svarar svarade svar svaret prata pratar pratade tala talar talade berätta berättar berättade höra hör hörde hört \
    titta tittar tittade läsa läser läste läst skriva skriver skrev skrivit skicka skickar skickade skickat ringa ringer ringde ringt öppna öppnar öppnade stänga stänger \
    stängde börja börjar började börjat sluta slutar slutade fortsätta fortsätter fortsatte hitta hittar hittade hittat leta letar söka söker sökte välja väljer valde \
    använda använder använde använt försöka försöker försökte försökt behöver behövde behövt behöva borde bör brukar brukade låta låter lät ligga ligger låg stå står stod \
    sitta sitter satt gå går gått åka åker åkte åkt resa reser flytta flyttar flyttade komma kommit vänta väntar väntade träffa träffar träffade träffas träffats träna \
    tränar tränade träning trädgård trädgården träd trä bygga bygger byggde byggt köpa köper köpte köpt sälja säljer betala betalar betalade kosta kostar pengar pris priset \
    kronor lägga lägger lade lagt sätta sätter satte ställa ställer visa visar visade visat ändra ändrar ändrade ändrat fungera fungerar fungerade funkar funka testa testar \
    testade fixa fixar fixade lösa löser löste problem problemet lösning lösningen fil filen filer filerna mapp dator datorn telefon telefonen mobil mobilen skärm skärmen \
    tangentbord tangentbordet program programmet kod koden sida sidan länk länken mejl mejla mejlet meddelande meddelandet bild bilden bilder bilderna musik film filmen bok \
    boken böcker spel spela spelar spelade namn namnet nummer text texten ord ordet orden språk information exempel sak saken saker sakerna sätt sättet del delen delar slut \
    slutet början plats platsen fall fallet anledning skillnad roligt rolig kul trevligt trevlig skönt skön fint fin fina vacker snygg glad ledsen trött arg orolig sjuk \
    frisk ont kroppen kropp huvud huvudet hand handen händer händerna arm armen ben benet fot öga ögon ögonen hjärta hjärtat hjärna hjärnan varm varmt kall kallt \
    väder vädret sol solen regn regnar snö sommar sommaren vinter vintern höst hösten vår våren röd rött blå blått grön grönt gul svart vit vitt full tom öppen öppet klar \
    klart färdig färdigt redo ensam ledig upptagen nästa sista senaste förra ungefär cirka omkring nära långsamt snabbt snabb fort direkt plötsligt äntligen dessutom \
    dock däremot alltså nämligen antingen varken medan innan tills trots enligt angående gällande förutom istället annars troligtvis förmodligen möjligen särskilt speciellt \
    framförallt åtminstone överallt någonstans någonting ingenting allting varje varandra sådan sådant sådana likadan olika samtidigt hittills intressant \
    intresserad intresse internet inköp tyvärr absolut exakt
    """.split(separator: " ").map(String.init)

    static let english = """
    the to and a of I in is that it for you was on with as have but be they this are not at we he or from by my so if what can all your will there just about one do me \
    would like when up out get more time no how know had has his her been their some good then than don't now them she him who which were did people think want see really \
    other also could make because its it's I'm into way back only go new well going work need first even any us our after where much right two very too here over over most \
    year years day days today tomorrow yesterday thing things something anything nothing everything someone anyone everyone should may might must same take still last long \
    little great own say said says tell told ask asked look looking looks find found use used using give gave given come came coming let put try trying tried keep help \
    please thank thanks hello hi hey sorry yes okay ok maybe probably actually already always never sometimes often again before while since until though although however \
    without within between through during against around down off away together each every many few less least another such those these why can't won't didn't doesn't isn't \
    wasn't couldn't wouldn't shouldn't haven't I've I'll I'd you're you've you'll we're we've we'll they're that's there's what's let's he's she's three four five six \
    seven eight nine ten hundred thousand week weeks month months hour hours minute minutes second seconds morning afternoon evening night monday tuesday wednesday thursday \
    friday saturday sunday january february march april june july august september october november december home house room door bed chair table car bus train road city \
    country world place family friend friends mother father mom dad brother sister son daughter child children kids man men woman women person doctor hospital school job \
    working worked works money buy bought sell pay paid cost price free food water coffee tea eat ate drink breakfast lunch dinner sleep slept wake feel feeling felt better \
    best worse worst bad nice happy sad tired sick pain body head hand hands arm leg foot eyes heart life live living lived read reading write writing wrote written send \
    sent sending call called calling talk talking speak hear heard listen watch watching play playing played open opened close closed start started starting stop stopped \
    finish finished done change changed changes move moved turn turned run running walk walking sit stand wait waiting meet meeting met leave left stay show showed shown \
    build building built create created add added remove removed delete fix fixed bug error problem problems issue issues question questions answer answers idea ideas reason \
    example number part point side end beginning case kind sort lot bit big small large high low short old young early late soon later ago next previous easy hard difficult \
    simple different important possible impossible available ready sure true false wrong correct full empty hot cold warm fast slow quick quickly slowly computer phone \
    screen keyboard key keys mouse window windows file files folder code program app application software system version update updated website page link email message \
    messages text word words language english swedish letter name names list line size font button click press type typing typed test testing tests data function functions \
    functional method class value values image images picture video music movie book game games check checked set setup setting settings install installed download upload save \
    saved copy paste select search understand understood remember forgot forget learn learned mean means meant believe hope wish love liked enjoy seem seems seemed happen \
    happened happens become became enough almost quite pretty rather especially exactly certainly definitely unfortunately finally instead otherwise therefore because \
    except including according wonder wondering able unable allow allowed support follow following followed bring brought hold held health healthy care careful carefully \
    interested interesting internet information
    """.split(separator: " ").map(String.init)

    /// Likely next words, most likely first.
    static let swedishNext: [String: String] = [
        "jag": "är har kan ska vill tror tycker behöver skulle vet hoppas", "du": "kan är har vill ska behöver får", "det": "är var finns kan har går blir ska", "vi": "kan ska har är får ses måste",
        "de": "är har kan ska som", "han": "är har var kan ska", "hon": "är har var kan ska", "man": "kan ska måste får inte", "är": "det en inte ett så jag bra", "har": "du jag en inte ett varit fått",
        "kan": "du jag inte man vi ni", "ska": "jag vi du vara göra ha", "vill": "ha jag du inte att gärna", "skulle": "vilja vara du jag kunna behöva", "vilja": "ha veta se göra att boka",
        "skulle vilja": "ha veta se göra boka", "att": "det jag göra få vara du se ha", "för": "att mig dig en det mycket", "tack": "för så snälla", "så": "att mycket att jag det bra", "tack så": "mycket",
        "tack för": "hjälpen att din det maten", "god": "morgon natt kväll jul", "hur": "mår är många mycket kan du gör", "hur mår": "du ni", "mår": "du bra jag inte", "vad": "är gör heter du kan menar tycker",
        "när": "du jag det kommer är vi", "var": "det är en inte så", "inte": "att har är kan det vara vad", "kan du": "hjälpa skicka göra komma ringa öppna", "du hjälpa": "mig till", "hjälpa": "mig till dig",
        "hjälp": "med av att", "mycket": "bra bättre mer för av", "bra": "att för jag dag och", "på": "en det att mig ett svenska", "i": "en det morgon dag ett kväll", "med": "en det att dig mig ett",
        "till": "en mig dig det och att", "om": "du det jag att en", "en": "bra stor liten ny del annan", "ett": "nytt bra stort par problem", "och": "det jag så en vi", "men": "det jag inte vi", "som": "är jag har en kan",
        "hej": "jag hur på alla", "ses": "vi i imorgon snart på", "vi ses": "i imorgon på snart", "jag tror": "att det inte", "tror": "att det inte jag", "jag är": "inte så en trött", "jag har": "en ett inte varit",
        "det är": "inte en bra så ett det", "behöver": "hjälp en du ett inte", "gärna": "ha en om", "måste": "vara ha jag vi göra", "med vänliga": "hälsningar", "vänliga": "hälsningar", "till exempel": "om en",
        "hoppas": "att du det allt", "tycker": "att jag det om", "vet": "inte att du jag", "från": "och en det mig", "den": "är här som har", "mig": "att en med om på", "dig": "att en med i",
    ].mapValues { $0 }
    static let englishNext: [String: String] = [
        "": "I the thanks hi can what", "i": "am have want think would need can will", "i would": "like be love", "thank": "you", "thank you": "for so very", "how": "are to do much is can", "how are": "you things we",
        "can": "you I we be", "can you": "please help send make tell", "please": "help let send make", "could you": "please help", "i want": "to a the", "want": "to a it", "need": "to a help", "going": "to on",
        "i am": "not going a in", "it": "is was would will", "it is": "a not the", "this": "is was", "of": "the a my", "in": "the a my", "on": "the my a", "to": "the be do get make", "let": "me us", "let me": "know",
    ]
}
