use chrono::{DateTime, Local, NaiveDate, NaiveDateTime, TimeZone, Utc};
use serde_json::{json, Value};

#[derive(Clone,Debug,PartialEq)]
pub(crate) enum ResultValue{
    Null,Boolean(bool),Number(f64),Text(String),Date(f64),List(Vec<ResultValue>),Error(String)
}

impl ResultValue{
    pub(crate) fn from_json(value:&Value)->Self{
        match value{
            Value::Null=>Self::Null,Value::Bool(value)=>Self::Boolean(*value),
            Value::Number(value)=>value.as_f64().map(Self::Number).unwrap_or(Self::Null),
            Value::String(value)=>Self::Text(value.clone()),
            Value::Array(values)=>Self::List(values.iter().map(Self::from_json).collect()),
            Value::Object(_)=>{
                let kind=value.get("type").or_else(||value.get("kind")).and_then(Value::as_str);
                match kind{
                    Some("date")=>value.get("value").and_then(Value::as_f64).map(Self::Date).unwrap_or(Self::Null),
                    Some("error")=>Self::Error(value.get("value").and_then(Value::as_str).unwrap_or("Formula error").into()),
                    Some(_)=>Self::from_json(&value["value"]),
                    _=>Self::Null
                }
            }
        }
    }
    pub(crate) fn number(&self)->Option<f64>{
        match self{
            Self::Number(number)=>number.is_finite().then_some(*number),
            Self::Boolean(value)=>Some(if *value{1.0}else{0.0}),
            Self::Text(text)=>text.trim().parse::<f64>().ok().filter(|n|n.is_finite()),
            Self::Date(value)=>Some(*value),_=>None
        }
    }
    pub(crate) fn date(&self)->Option<f64>{
        match self{
            Self::Date(value)=>Some(*value),Self::Text(value)=>parse_date(value),
            Self::Number(value) if value.is_finite()=>Some(if *value>100_000_000_000.0{value/1000.0}else{*value}),
            _=>None
        }
    }
    pub(crate) fn truthy(&self)->bool{
        match self{
            Self::Null|Self::Error(_)=>false,Self::Boolean(value)=>*value,
            Self::Number(value)=>*value!=0.0&&!value.is_nan(),
            Self::Text(value)=>!value.is_empty()&&!value.eq_ignore_ascii_case("false")&&value!="0",
            Self::Date(_)=>true,Self::List(values)=>!values.is_empty()
        }
    }
    pub(crate) fn empty(&self)->bool{
        match self{Self::Null|Self::Error(_)=>true,Self::Text(value)=>value.is_empty(),Self::List(values)=>values.is_empty(),_=>false}
    }
    pub(crate) fn text(&self)->String{self.formatted(&Value::Null)}
    pub(crate) fn formatted(&self,format:&Value)->String{
        match self{
            Self::Null=>String::new(),Self::Error(message)=>format!("#ERROR: {message}"),
            Self::Boolean(value)=>value.to_string(),Self::Text(text)=>text.clone(),
            Self::Date(epoch)=>local_datetime(*epoch).map(|d|d.format("%Y-%m-%d").to_string()).unwrap_or_default(),
            Self::List(values)=>values.iter().map(Self::text).filter(|s|!s.is_empty()).collect::<Vec<_>>().join(", "),
            Self::Number(number)=>{
                if !number.is_finite(){return "0".into();}
                let kind=format.as_str().or_else(||format.as_object().and_then(|o|o.keys().next().map(String::as_str))).unwrap_or("automatic");
                match kind{
                    "number"=>{
                        let decimals=format["number"]["decimals"].as_u64().or_else(||format["decimals"].as_u64()).unwrap_or(0).min(6) as usize;
                        format!("{number:.decimals$}")
                    }
                    "currency"=>{
                        let symbol=format["currency"]["symbol"].as_str().or_else(||format["symbol"].as_str()).unwrap_or("$");
                        format!("{symbol}{number:.2}")
                    }
                    "percent"|"progressBar"=>{
                        let scaled=if number.abs()<=1.0{number*100.0}else{*number};
                        if scaled.fract()==0.0{format!("{scaled:.0}%")}else{format!("{scaled:.1}%")}
                    }
                    "isoDate"=>local_datetime(*number).map(|d|d.format("%Y-%m-%d").to_string()).unwrap_or_default(),
                    _=>{
                        if number.fract()==0.0&&number.abs()<i64::MAX as f64{return format!("{number:.0}");}
                        format!("{number:.2}").trim_end_matches('0').trim_end_matches('.').to_owned()
                    }
                }
            }
        }
    }
    pub(crate) fn json(&self)->Value{
        let (kind,value)=match self{
            Self::Null=>("null",Value::Null),Self::Boolean(v)=>("boolean",json!(v)),Self::Number(v)=>("number",json!(v)),
            Self::Text(v)=>("text",json!(v)),Self::Date(v)=>("date",json!(v)),Self::Error(v)=>("error",json!(v)),
            Self::List(v)=>("list",Value::Array(v.iter().map(|value|value.json()["value"].clone()).collect()))
        };
        json!({"type":kind,"kind":kind,"value":value,"displayText":self.text(),"formatted":self.text(),"isError":matches!(self,Self::Error(_))})
    }
}

pub(crate) fn local_datetime(epoch:f64)->Option<DateTime<Local>>{
    if !epoch.is_finite(){return None;}
    let seconds=epoch.floor();
    if seconds<i64::MIN as f64||seconds>i64::MAX as f64{return None;}
    let nanos=((epoch-seconds)*1_000_000_000.0).floor().clamp(0.0,999_999_999.0) as u32;
    DateTime::<Utc>::from_timestamp(seconds as i64,nanos).map(|date|date.with_timezone(&Local))
}

pub(crate) fn start_of_day(epoch:f64)->Option<f64>{
    let date=local_datetime(epoch)?.date_naive().and_hms_opt(0,0,0)?;
    Local.from_local_datetime(&date).earliest().map(|d|d.timestamp() as f64)
}

pub(crate) fn parse_date(raw:&str)->Option<f64>{
    let raw=raw.trim();
    if raw.is_empty(){return None;}
    if let Ok(date)=DateTime::parse_from_rfc3339(raw){return Some(date.timestamp_millis() as f64/1000.0);}
    for pattern in ["%Y-%m-%d %H:%M","%Y-%m-%dT%H:%M:%S"]{
        if let Ok(date)=NaiveDateTime::parse_from_str(raw,pattern){
            if let Some(date)=Local.from_local_datetime(&date).earliest(){return Some(date.timestamp() as f64);}
        }
    }
    for pattern in ["%Y-%m-%d","%Y/%m/%d","%b %e, %Y"]{
        if let Ok(date)=NaiveDate::parse_from_str(raw,pattern){
            if let Some(date)=date.and_hms_opt(0,0,0).and_then(|d|Local.from_local_datetime(&d).earliest()){
                return Some(date.timestamp() as f64);
            }
        }
    }
    None
}
