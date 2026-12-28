'use client';

// Words on the Costing screens in English (default), Hindi or Marathi. Each person's choice is kept on their device.
// Only labels change: item names, codes, materials and the client's own text stay as written, so nothing is mistranslated.
import { useCallback, useEffect, useState } from 'react';

export type Lang = 'en' | 'hi' | 'mr';
export const LANGS: { code: Lang; label: string }[] = [{ code: 'en', label: 'English' }, { code: 'hi', label: 'हिंदी' }, { code: 'mr', label: 'मराठी' }];
const KEY = 'ms.costing.lang';
const EVT = 'ms-costing-lang';

const W = {
  // navigation
  desk: ['Costing desk', 'कॉस्टिंग डेस्क', 'कॉस्टिंग डेस्क'],
  projects: ['Projects', 'प्रोजेक्ट', 'प्रोजेक्ट'],
  requests: ['Requests from Sales', 'सेल्स की रिक्वेस्ट', 'सेल्सच्या रिक्वेस्ट'],
  sheets: ['Cost sheets', 'कॉस्ट शीट', 'कॉस्ट शीट'],
  sizes: ['Size pricing', 'साइज़ प्राइसिंग', 'साइज प्राइसिंग'],
  rates: ['Rates', 'रेट', 'दर'],
  mrp_changes: ['MRP changes', 'MRP बदलाव', 'MRP बदल'],
  settings: ['Settings', 'सेटिंग', 'सेटिंग'],
  history: ['History & search', 'इतिहास और खोज', 'इतिहास व शोध'],
  my_tasks: ['My tasks', 'मेरे काम', 'माझी कामे'],
  // desk
  desk_sub: ['Everything waiting for you, most urgent first.', 'आपके लिए सभी काम, सबसे ज़रूरी पहले।', 'तुमच्यासाठी सर्व कामे, सर्वात तातडीचे आधी.'],
  search_all: ['Search projects, items, sheets, materials…', 'प्रोजेक्ट, आइटम, शीट, मटेरियल खोजें…', 'प्रोजेक्ट, आयटम, शीट, मटेरियल शोधा…'],
  new_project: ['New project from files', 'फ़ाइलों से नया प्रोजेक्ट', 'फाइल्सवरून नवीन प्रोजेक्ट'],
  new_product: ['Cost one product', 'एक प्रोडक्ट की कॉस्टिंग', 'एका प्रोडक्टचे कॉस्टिंग'],
  waiting_you: ['Waiting for you', 'आपके लिए बाकी', 'तुमच्यासाठी बाकी'],
  overdue: ['Overdue', 'देर हो चुकी', 'उशीर झालेले'],
  with_gm: ['With GM / MD', 'GM / MD के पास', 'GM / MD कडे'],
  items_to_check: ['Items to check', 'जाँचने के आइटम', 'तपासायचे आयटम'],
  done_month: ['Finished this month', 'इस महीने पूरे', 'या महिन्यात पूर्ण'],
  turnaround: ['Average turnaround', 'औसत समय', 'सरासरी वेळ'],
  work_list: ['Work list', 'काम की सूची', 'कामांची यादी'],
  nothing: ['Nothing here.', 'यहाँ कुछ नहीं।', 'इथे काही नाही.'],
  due: ['Due', 'तारीख', 'मुदत'],
  open: ['Open', 'खोलें', 'उघडा'],
  // project
  project: ['Project', 'प्रोजेक्ट', 'प्रोजेक्ट'],
  files: ['Client files', 'क्लाइंट की फ़ाइलें', 'क्लायंटच्या फाइल्स'],
  read_files: ['Read the files', 'फ़ाइलें पढ़ें', 'फाइल्स वाचा'],
  read_again: ['Read again', 'फिर से पढ़ें', 'पुन्हा वाचा'],
  reading_pages: ['Reading every page and drawing…', 'हर पेज और ड्रॉइंग पढ़ रहे हैं…', 'प्रत्येक पान आणि ड्रॉइंग वाचत आहे…'],
  checking: ['Checking the pack and matching similar products…', 'पूरा पैक जाँच रहे हैं और मिलते-जुलते प्रोडक्ट ढूँढ रहे हैं…', 'संपूर्ण पॅक तपासत आहे आणि सारखे प्रोडक्ट शोधत आहे…'],
  items: ['Items', 'आइटम', 'आयटम'],
  questions: ['Questions', 'सवाल', 'प्रश्न'],
  activity: ['Activity', 'गतिविधि', 'हालचाल'],
  to_cost: ['To cost', 'कॉस्टिंग बाकी', 'कॉस्टिंग बाकी'],
  to_check: ['To check', 'जाँच बाकी', 'तपासणी बाकी'],
  confirmed: ['Confirmed', 'पक्का', 'पक्के'],
  excluded: ['Left out', 'छोड़ा गया', 'वगळले'],
  make: ['We make', 'हम बनाते हैं', 'आम्ही बनवतो'],
  buy_in: ['Buy in', 'बाहर से खरीद', 'बाहेरून खरेदी'],
  exclude: ['Leave out', 'छोड़ दें', 'वगळा'],
  qty: ['Qty', 'मात्रा', 'नग'],
  size: ['Size', 'साइज़', 'साइज'],
  materials: ['Materials', 'मटेरियल', 'मटेरियल'],
  finish: ['Finish', 'फ़िनिश', 'फिनिश'],
  notes: ['Notes', 'नोट', 'नोंद'],
  page: ['Page', 'पेज', 'पान'],
  start_from: ['Start from a similar product', 'मिलते-जुलते प्रोडक्ट से शुरू करें', 'सारख्या प्रोडक्टपासून सुरू करा'],
  start_blank: ['Start blank', 'खाली शुरू करें', 'रिकामे सुरू करा'],
  scaled_from: ['Scaled from', 'इससे स्केल किया', 'यावरून स्केल केले'],
  copy_to: ['Use this costing for…', 'यह कॉस्टिंग इनके लिए भी…', 'हे कॉस्टिंग यांच्यासाठीही…'],
  confirm_item: ['Confirm this item', 'यह आइटम पक्का करें', 'हा आयटम पक्का करा'],
  unconfirm: ['Change again', 'फिर बदलें', 'पुन्हा बदला'],
  checks: ['Before confirming', 'पक्का करने से पहले', 'पक्के करण्यापूर्वी'],
  tick_checked: ['I have checked this', 'मैंने जाँच लिया', 'मी तपासले'],
  must_fix: ['Must be fixed', 'ठीक करना ज़रूरी', 'दुरुस्त करणे आवश्यक'],
  unit_cost: ['Unit cost', 'एक नग की लागत', 'एका नगाची किंमत'],
  mrp: ['MRP', 'MRP', 'MRP'],
  margin: ['Margin', 'मार्जिन', 'मार्जिन'],
  floor: ['Floor', 'न्यूनतम', 'किमान'],
  project_price: ['Project price', 'प्रोजेक्ट प्राइस', 'प्रोजेक्ट किंमत'],
  total: ['Total', 'कुल', 'एकूण'],
  expected_discount: ['Expected discount to client', 'क्लाइंट को अनुमानित छूट', 'क्लायंटला अपेक्षित सूट'],
  buy_cost: ['Buying cost per piece (₹)', 'एक नग की खरीद कीमत (₹)', 'एका नगाची खरेदी किंमत (₹)'],
  supplier_note: ['Supplier / quote note', 'सप्लायर / कोटेशन नोट', 'सप्लायर / कोटेशन नोंद'],
  aimed_margin: ['Margin aimed for (%)', 'लक्ष्य मार्जिन (%)', 'अपेक्षित मार्जिन (%)'],
  offer_mrp: ['MRP to offer (leave empty for suggested)', 'ऑफ़र MRP (सुझाव के लिए खाली छोड़ें)', 'ऑफर MRP (सुचवलेल्यासाठी रिकामे ठेवा)'],
  finish_project: ['Finish and send for approval', 'पूरा करें और मंज़ूरी के लिए भेजें', 'पूर्ण करा आणि मंजुरीसाठी पाठवा'],
  approve: ['Approve', 'मंज़ूर करें', 'मंजूर करा'],
  send_back: ['Send back', 'वापस भेजें', 'परत पाठवा'],
  send_sales: ['Send prices to Sales', 'सेल्स को प्राइस भेजें', 'सेल्सला किंमती पाठवा'],
  reopen: ['Reopen', 'फिर खोलें', 'पुन्हा उघडा'],
  q_mine: ['Do you know these?', 'क्या आपको इनका जवाब पता है?', 'यांची उत्तरे तुम्हाला माहीत आहेत का?'],
  q_mine_sub: ['Answer what you already know from the meeting or the client. Send the rest on.', 'जो मीटिंग या क्लाइंट से पता है उसका जवाब दें। बाकी आगे भेजें।', 'मीटिंग किंवा क्लायंटकडून माहीत असलेली उत्तरे द्या. बाकी पुढे पाठवा.'],
  q_designer: ['With the designer', 'डिज़ाइनर के पास', 'डिझायनरकडे'],
  q_client: ['With the client', 'क्लाइंट के पास', 'क्लायंटकडे'],
  q_done: ['Answered', 'जवाब मिल गए', 'उत्तरे मिळाली'],
  q_i_know: ['I know', 'मुझे पता है', 'मला माहीत आहे'],
  q_ask_designer: ['Ask designer', 'डिज़ाइनर से पूछें', 'डिझायनरला विचारा'],
  q_ask_client: ['Ask client', 'क्लाइंट से पूछें', 'क्लायंटला विचारा'],
  q_not_needed: ['Not needed', 'ज़रूरत नहीं', 'गरज नाही'],
  q_from: ['Where is this from?', 'यह कहाँ से पता चला?', 'हे कुठून कळले?'],
  q_meeting: ['Meeting', 'मीटिंग', 'मीटिंग'],
  q_client_call: ['Client call', 'क्लाइंट से बात', 'क्लायंटशी बोलणे'],
  q_email: ['Email / WhatsApp', 'ईमेल / व्हाट्सएप', 'ईमेल / व्हॉट्सॲप'],
  q_own: ['My judgement', 'मेरा अनुमान', 'माझा अंदाज'],
  q_reply: ['Write their reply', 'उनका जवाब लिखें', 'त्यांचे उत्तर लिहा'],
  q_back: ['Back to me', 'मेरे पास वापस', 'माझ्याकडे परत'],
  q_pdf_designer: ['PDF for designer', 'डिज़ाइनर के लिए PDF', 'डिझायनरसाठी PDF'],
  q_pdf_client: ['PDF for client', 'क्लाइंट के लिए PDF', 'क्लायंटसाठी PDF'],
  q_save: ['Save answer', 'जवाब सेव करें', 'उत्तर सेव्ह करा'],
  q_all_done: ['Nothing left for you here.', 'यहाँ आपके लिए कुछ बाकी नहीं।', 'इथे तुमच्यासाठी काही बाकी नाही.'],
  mat_col: ['Material', 'मटेरियल', 'मटेरियल'],
  grade: ['Grade / rate', 'ग्रेड / रेट', 'ग्रेड / दर'],
  weight: ['Weight / qty', 'वज़न / मात्रा', 'वजन / प्रमाण'],
  cost: ['Cost', 'लागत', 'खर्च'],
  own_rate: ['Own rate', 'अपना रेट', 'स्वतःचा दर'],
  add: ['Add', 'जोड़ें', 'जोडा'],
  store_item: ['+ store item', '+ स्टोर आइटम', '+ स्टोअर आयटम'],
  other_costs: ['Other costs', 'अन्य लागत', 'इतर खर्च'],
  paper_read: ['Read figures', 'आंकड़े पढ़ें', 'आकडे वाचा'],
  paper_reading: ['Reading…', 'पढ़ रहे हैं…', 'वाचत आहे…'],
  paper_title: ['Figures on your paper', 'आपके कागज़ पर आंकड़े', 'तुमच्या कागदावरील आकडे'],
  paper_sub: ['Read by AI. Check each against your paper before using them.', 'AI ने पढ़ा है। इस्तेमाल से पहले हर आंकड़ा अपने कागज़ से मिलाएँ।', 'AI ने वाचले आहे. वापरण्यापूर्वी प्रत्येक आकडा कागदाशी तपासा.'],
  paper_use: ['Use these figures', 'ये आंकड़े लगाएँ', 'हे आकडे वापरा'],
  paper_on_paper: ['On paper', 'कागज़ पर', 'कागदावर'],
  paper_on_screen: ['Now', 'अभी', 'आत्ता'],
  paper_unclear: ['Could not read', 'पढ़ा नहीं जा सका', 'वाचता आले नाही'],
  paper_not_on: ['On screen but not on the paper (kept)', 'स्क्रीन पर है पर कागज़ पर नहीं (रखा गया)', 'स्क्रीनवर आहे पण कागदावर नाही (ठेवले)'],
  voice_title: ['Speak the figures', 'आंकड़े बोलकर भरें', 'आकडे बोलून भरा'],
  voice_sub: ['Say them in English, Hindi or Marathi, e.g. "aluminium saadhe teen kilo rate 500, cushion 1300". Correct the words if needed, then fill.',
    'अंग्रेज़ी, हिंदी या मराठी में बोलें, जैसे "अल्युमिनियम साढ़े तीन किलो रेट 500, कुशन 1300"। ज़रूरत हो तो शब्द सुधारें, फिर भरें।',
    'इंग्रजी, हिंदी किंवा मराठीत बोला, उदा. "अॅल्युमिनियम साडे तीन किलो रेट 500, कुशन 1300". गरज असल्यास शब्द दुरुस्त करा, मग भरा.'],
  voice_speak: ['Speak', 'बोलें', 'बोला'],
  voice_stop: ['Stop', 'रोकें', 'थांबा'],
  voice_fill: ['Fill from what I said', 'मेरे बोले से भरें', 'मी बोललेल्यातून भरा'],
  voice_working: ['Understanding…', 'समझ रहे हैं…', 'समजून घेत आहे…'],
  voice_none: ['This browser has no microphone typing. Use Chrome, or type the words here.', 'इस ब्राउज़र में बोलकर लिखना नहीं है। Chrome इस्तेमाल करें, या यहाँ लिखें।', 'या ब्राउझरमध्ये बोलून लिहिणे नाही. Chrome वापरा, किंवा इथे लिहा.'],
  voice_result: ['Figures you said', 'आपके बोले आंकड़े', 'तुम्ही बोललेले आकडे'],
  voice_result_sub: ['Understood by AI. Check each before using them.', 'AI ने समझा है। इस्तेमाल से पहले हर आंकड़ा जाँचें।', 'AI ने समजले आहे. वापरण्यापूर्वी प्रत्येक आकडा तपासा.'],
  voice_said: ['You said', 'आपने कहा', 'तुम्ही म्हणालात'],
  voice_not_on: ['On screen but not said (kept)', 'स्क्रीन पर है पर बोला नहीं (रखा गया)', 'स्क्रीनवर आहे पण बोलले नाही (ठेवले)'],
  voice_unclear: ['Not clear', 'साफ़ नहीं', 'स्पष्ट नाही'],
  dw_btn: ['Weight from drawing', 'ड्रॉइंग से वज़न', 'ड्रॉइंगवरून वजन'],
  dw_reading: ['Reading the drawing…', 'ड्रॉइंग पढ़ रहे हैं…', 'ड्रॉइंग वाचत आहे…'],
  dw_title: ['Weight from the drawing', 'ड्रॉइंग से वज़न', 'ड्रॉइंगवरून वजन'],
  dw_sub: ['Frame parts read by AI; the kg are worked out from section × length × count. Check each row.', 'फ्रेम के हिस्से AI ने पढ़े; किलो सेक्शन × लंबाई × गिनती से निकाले गए। हर लाइन जाँचें।', 'फ्रेमचे भाग AI ने वाचले; किलो सेक्शन × लांबी × संख्येवरून काढले. प्रत्येक ओळ तपासा.'],
  dw_written: ['Written on the drawing', 'ड्रॉइंग पर लिखा', 'ड्रॉइंगवर लिहिलेले'],
  dw_measured: ['Worked out from overall sizes', 'कुल साइज़ से निकाला', 'एकूण मापावरून काढले'],
  dw_assumed: ['Not shown: usual size, check it', 'दिखाया नहीं: आम साइज़, जाँचें', 'दाखवलेले नाही: नेहमीचे माप, तपासा'],
  dw_part: ['Part', 'हिस्सा', 'भाग'],
  dw_metal: ['Metal', 'धातु', 'धातू'],
  dw_shape: ['Section', 'सेक्शन', 'सेक्शन'],
  dw_size: ['Size mm', 'साइज़ mm', 'माप mm'],
  dw_len: ['Length mm', 'लंबाई mm', 'लांबी mm'],
  dw_count: ['Nos', 'नग', 'नग'],
  dw_parts: ['parts', 'हिस्से', 'भाग'],
  dw_add: ['Add a part', 'हिस्सा जोड़ें', 'भाग जोडा'],
  dw_guessed: ['sizes are not on the drawing. Check them against your usual sections.', 'साइज़ ड्रॉइंग पर नहीं हैं। अपने आम सेक्शन से जाँचें।', 'मापे ड्रॉइंगवर नाहीत. तुमच्या नेहमीच्या सेक्शनशी तपासा.'],
  dw_bad: ['rows need a size that fits the section, a length and a count.', 'लाइनों में सेक्शन के हिसाब से साइज़, लंबाई और गिनती चाहिए।', 'ओळींना सेक्शननुसार माप, लांबी आणि संख्या हवी.'],
  dw_net: ['Net weight before waste: the sheet adds the waste % of each line.', 'वेस्ट से पहले का वज़न: शीट हर लाइन का वेस्ट % जोड़ती है।', 'वेस्टपूर्वीचे वजन: शीट प्रत्येक ओळीचा वेस्ट % जोडते.'],
  dw_send: ['Compare with the sheet', 'शीट से मिलाएँ', 'शीटशी तुलना करा'],
  dw_result: ['Weights from the drawing', 'ड्रॉइंग से वज़न', 'ड्रॉइंगवरून वजन'],
  dw_result_sub: ['Worked out from the parts you checked. Nothing changes until you use them.', 'आपके जाँचे हिस्सों से निकाला। इस्तेमाल करने तक कुछ नहीं बदलेगा।', 'तुम्ही तपासलेल्या भागांवरून काढले. वापरेपर्यंत काही बदलणार नाही.'],
  dw_col: ['Drawing', 'ड्रॉइंग', 'ड्रॉइंग'],
  dw_not_on: ['On screen but not from the drawing (kept)', 'स्क्रीन पर है पर ड्रॉइंग से नहीं (रखा गया)', 'स्क्रीनवर आहे पण ड्रॉइंगवरून नाही (ठेवले)'],
  dw_photo: ['Weight', 'वज़न', 'वजन'],
  check_title: ['Second check: your past costings', 'दूसरी जाँच: आपकी पुरानी कॉस्टिंग', 'दुसरी तपासणी: तुमची जुनी कॉस्टिंग'],
  check_sub: ['Compared with approved costings of the same type. A point to look at, not an error.', 'उसी प्रकार की मंज़ूर कॉस्टिंग से तुलना। देखने की बात, गलती नहीं।', 'त्याच प्रकारच्या मंजूर कॉस्टिंगशी तुलना. पाहण्याचा मुद्दा, चूक नाही.'],
  closest: ['Closest in your costings', 'आपकी कॉस्टिंग में सबसे नज़दीक', 'तुमच्या कॉस्टिंगमध्ये सर्वात जवळ'],
  sheet_total_was: ['Your old sheet said TOTAL', 'पुरानी शीट में TOTAL था', 'जुन्या शीटमध्ये TOTAL होता'],
  question_pdf: ['Questions PDF', 'सवालों की PDF', 'प्रश्नांची PDF'],
  priced_list: ['Priced list', 'प्राइस लिस्ट', 'किंमत यादी'],
  add_question: ['Add a question', 'सवाल जोड़ें', 'प्रश्न जोडा'],
  assumption: ['We price on', 'हम इस पर प्राइस करेंगे', 'आम्ही यावर किंमत लावू'],
  answered: ['Answered', 'जवाब मिला', 'उत्तर मिळाले'],
  answer: ['Answer', 'जवाब', 'उत्तर'],
  high: ['High', 'ज़्यादा', 'जास्त'], medium: ['Medium', 'मध्यम', 'मध्यम'], low: ['Low', 'कम', 'कमी'],
  // editor
  lines: ['Cost lines', 'लागत की लाइनें', 'खर्चाच्या ओळी'],
  frame: ['Frame and metal', 'फ़्रेम और मेटल', 'फ्रेम आणि मेटल'],
  weave: ['Weaving', 'बुनाई', 'विणकाम'],
  upholstery: ['Fabric and cushions', 'कपड़ा और कुशन', 'कापड आणि कुशन'],
  finishing: ['Coating, paint and polish', 'कोटिंग, पेंट और पॉलिश', 'कोटिंग, पेंट आणि पॉलिश'],
  wood_stone: ['Wood, stone and glass', 'लकड़ी, पत्थर और काँच', 'लाकूड, दगड आणि काच'],
  labour: ['Labour', 'मज़दूरी', 'मजुरी'],
  other: ['Hardware and other', 'हार्डवेयर और अन्य', 'हार्डवेअर व इतर'],
  add_material: ['+ Material', '+ मटेरियल', '+ मटेरियल'],
  add_amount: ['+ Amount', '+ रकम', '+ रक्कम'],
  pick_grade: ['Pick a grade…', 'ग्रेड चुनें…', 'ग्रेड निवडा…'],
  no_grade_yet: ['No grade yet: type your rate ↓', 'अभी कोई ग्रेड नहीं: अपना रेट लिखें ↓', 'अजून ग्रेड नाही: तुमचा रेट लिहा ↓'],
  pick_material: ['Pick a material…', 'मटेरियल चुनें…', 'मटेरियल निवडा…'],
  pick_head: ['Pick a cost head…', 'खर्च का प्रकार चुनें…', 'खर्चाचा प्रकार निवडा…'],
  waste: ['waste', 'वेस्ट', 'वेस्ट'],
  no_rate: ['no rate', 'रेट नहीं', 'दर नाही'],
  suggested: ['suggested', 'सुझाव', 'सुचवलेले'],
  saving: ['Saving…', 'सेव हो रहा है…', 'सेव्ह होत आहे…'],
  saved: ['Saved · worked out by the server', 'सेव हुआ · सर्वर ने गणना की', 'सेव्ह झाले · सर्व्हरने गणना केली'],
  cost_price: ['Cost and price', 'लागत और कीमत', 'किंमत आणि दर'],
  materials_cost: ['Materials', 'मटेरियल', 'मटेरियल'],
  fixed_cost: ['Fixed amounts', 'फ़िक्स रकम', 'ठराविक रक्कम'],
  factory_exp: ['Factory expense', 'फ़ैक्ट्री खर्च', 'फॅक्टरी खर्च'],
  transport: ['Transport', 'ट्रांसपोर्ट', 'वाहतूक'],
  price: ['Price', 'कीमत', 'किंमत'],
  suggested_mrp: ['Suggested MRP', 'सुझाई गई MRP', 'सुचवलेली MRP'],
  channels: ['Channels and margins', 'चैनल और मार्जिन', 'चॅनेल आणि मार्जिन'],
  working_papers: ['Photos of my working', 'मेरे हिसाब की फ़ोटो', 'माझ्या हिशोबाचे फोटो'],
  take_photo: ['Take photo', 'फ़ोटो लें', 'फोटो काढा'],
  add_file: ['Add file', 'फ़ाइल जोड़ें', 'फाइल जोडा'],
  versions: ['History of this costing', 'इस कॉस्टिंग का इतिहास', 'या कॉस्टिंगचा इतिहास'],
  earlier: ['Earlier costings of this item', 'इस आइटम की पुरानी कॉस्टिंग', 'या आयटमची जुनी कॉस्टिंग'],
  no_history: ['No earlier figures yet.', 'अभी कोई पुराना हिसाब नहीं।', 'अजून जुना हिशोब नाही.'],
  source_page: ['Source page', 'मूल पेज', 'मूळ पान'],
  language: ['Language', 'भाषा', 'भाषा'],
} as const;

export type WordKey = keyof typeof W;
const IDX: Record<Lang, number> = { en: 0, hi: 1, mr: 2 };

export function useLang() {
  const [lang, setLangState] = useState<Lang>('en');
  useEffect(() => {
    const read = () => { const v = (typeof window !== 'undefined' && localStorage.getItem(KEY)) as Lang | null; setLangState(v === 'hi' || v === 'mr' ? v : 'en'); };
    read();
    window.addEventListener(EVT, read);
    return () => window.removeEventListener(EVT, read);
  }, []);
  const setLang = useCallback((l: Lang) => { localStorage.setItem(KEY, l); window.dispatchEvent(new Event(EVT)); }, []);
  const t = useCallback((k: WordKey) => W[k][IDX[lang]] || W[k][0], [lang]);
  return { lang, setLang, t };
}

export function LangSwitch() {
  const { lang, setLang, t } = useLang();
  return (
    <div className="flex items-center gap-1 text-xs" aria-label={t('language')}>
      {LANGS.map((l) => (
        <button key={l.code} onClick={() => setLang(l.code)}
          className={`rounded-full border px-2.5 py-1 font-semibold ${lang === l.code ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
          {l.label}
        </button>
      ))}
    </div>
  );
}
