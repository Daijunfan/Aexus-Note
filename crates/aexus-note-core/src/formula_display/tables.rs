pub(super) fn symbol(command: &str) -> Option<&'static str> {
    Some(match command {
        "alpha"=>"α","beta"=>"β","gamma"=>"γ","delta"=>"δ","epsilon"|"varepsilon"=>"ε","zeta"=>"ζ","eta"=>"η",
        "theta"=>"θ","vartheta"=>"ϑ","iota"=>"ι","kappa"=>"κ","lambda"=>"λ","mu"=>"μ","nu"=>"ν","xi"=>"ξ",
        "omicron"=>"ο","pi"=>"π","varpi"=>"ϖ","rho"=>"ρ","varrho"=>"ϱ","sigma"=>"σ","varsigma"=>"ς","tau"=>"τ",
        "upsilon"=>"υ","phi"|"varphi"=>"φ","chi"=>"χ","psi"=>"ψ","omega"=>"ω","Gamma"=>"Γ","Delta"=>"Δ",
        "Theta"=>"Θ","Lambda"=>"Λ","Xi"=>"Ξ","Pi"=>"Π","Sigma"=>"Σ","Upsilon"=>"Υ","Phi"=>"Φ","Psi"=>"Ψ","Omega"=>"Ω",
        "cap"=>"∩","cup"=>"∪","bigcap"=>"⋂","bigcup"=>"⋃","subset"=>"⊂","subseteq"=>"⊆","nsubseteq"=>"⊈","subsetneq"=>"⊊",
        "supset"=>"⊃","supseteq"=>"⊇","nsupseteq"=>"⊉","in"=>"∈","notin"=>"∉","ni"=>"∋","emptyset"|"varnothing"=>"∅",
        "setminus"=>"∖","forall"=>"∀","exists"=>"∃","nexists"=>"∄","neg"|"lnot"=>"¬","land"|"wedge"=>"∧",
        "lor"|"vee"=>"∨","top"=>"⊤","bot"=>"⊥","therefore"=>"∴","because"=>"∵","vdash"=>"⊢","models"=>"⊨",
        "le"|"leq"|"leqslant"=>"≤","ge"|"geq"|"geqslant"=>"≥","ne"|"neq"=>"≠","approx"=>"≈",
        "equiv"=>"≡","cong"=>"≅","sim"=>"∼","simeq"=>"≃","propto"=>"∝","ll"=>"≪","gg"=>"≫","prec"=>"≺","succ"=>"≻",
        "preceq"=>"≼","succeq"=>"≽","perp"=>"⊥","parallel"=>"∥","mid"=>"∣","nmid"=>"∤","asymp"=>"≍","doteq"=>"≐",
        "times"=>"×","cdot"=>"·","cdots"=>"⋯","ldots"|"dots"=>"…","vdots"=>"⋮","ddots"=>"⋱","pm"=>"±","mp"=>"∓",
        "div"=>"÷","ast"=>"∗","star"=>"⋆","circ"=>"∘","bullet"=>"•","oplus"=>"⊕","ominus"=>"⊖","otimes"=>"⊗","oslash"=>"⊘",
        "odot"=>"⊙","bigoplus"=>"⨁","bigotimes"=>"⨂","infty"=>"∞","partial"=>"∂","nabla"=>"∇","sum"=>"∑","prod"=>"∏",
        "coprod"=>"∐","int"=>"∫","iint"=>"∬","iiint"=>"∭","oint"=>"∮","hbar"=>"ℏ","ell"=>"ℓ","Re"=>"ℜ","Im"=>"ℑ",
        "aleph"=>"ℵ","wp"=>"℘","prime"=>"′","degree"=>"°","to"|"rightarrow"=>"→","longrightarrow"=>"⟶",
        "leftarrow"=>"←","longleftarrow"=>"⟵","leftrightarrow"=>"↔","longleftrightarrow"=>"⟷","Rightarrow"|"implies"=>"⇒",
        "Longrightarrow"=>"⟹","Leftarrow"=>"⇐","Longleftarrow"=>"⟸","Leftrightarrow"|"iff"=>"⇔",
        "Longleftrightarrow"=>"⟺","mapsto"=>"↦","longmapsto"=>"⟼","uparrow"=>"↑","downarrow"=>"↓",
        "updownarrow"=>"↕","nearrow"=>"↗","searrow"=>"↘","swarrow"=>"↙","nwarrow"=>"↖","hookrightarrow"=>"↪","hookleftarrow"=>"↩",
        "Vert"|"lVert"|"rVert"=>"‖","vert"|"lvert"|"rvert"=>"|","langle"=>"⟨","rangle"=>"⟩",
        "lfloor"=>"⌊","rfloor"=>"⌋","lceil"=>"⌈","rceil"=>"⌉","lbrace"=>"{","rbrace"=>"}","angle"=>"∠","triangle"=>"△",
        "square"=>"□","blacksquare"=>"■","diamond"=>"◇","dagger"=>"†","ddagger"=>"‡","colon"=>":","checkmark"=>"✓",
        _=>return None,
    })
}

pub(super) fn spacing(command: &str) -> bool {
    matches!(command,"quad"|"qquad"|"enspace"|"thinspace"|"medspace"|"thickspace"|"negthinspace"|"hfill")
}
pub(super) fn sizing(command: &str) -> bool {
    matches!(command,"left"|"right"|"big"|"Big"|"bigg"|"Bigg"|"bigl"|"bigr"|"Bigl"|"Bigr"|"biggl"|"biggr"|"Biggl"|"Biggr"
        |"middle"|"displaystyle"|"textstyle"|"scriptstyle"|"scriptscriptstyle"|"limits"|"nolimits"|"nonumber"|"notag"|"allowbreak")
}
pub(super) fn operator(command: &str) -> bool {
    matches!(command,"sin"|"cos"|"tan"|"cot"|"sec"|"csc"|"arcsin"|"arccos"|"arctan"|"sinh"|"cosh"|"tanh"|"coth"
        |"log"|"ln"|"exp"|"det"|"dim"|"ker"|"hom"|"deg"|"gcd"|"lcm"|"min"|"max"|"sup"|"inf"|"lim"
        |"limsup"|"liminf"|"arg"|"Pr"|"rank"|"tr"|"span")
}
pub(super) fn structured(command: &str) -> bool {
    matches!(command,"begin"|"end"|"frac"|"dfrac"|"tfrac"|"cfrac"|"binom"|"dbinom"|"tbinom"|"sqrt"|"mathbb"
        |"text"|"textrm"|"textbf"|"textit"|"texttt"|"mbox"|"mathrm"|"mathbf"|"mathit"|"mathsf"|"mathtt"
        |"mathcal"|"mathfrak"|"operatorname"|"boldsymbol"|"bm"|"vec"|"overrightarrow"|"hat"|"widehat"
        |"bar"|"overline"|"tilde"|"widetilde"|"dot"|"ddot"|"hspace"|"vspace"|"phantom"|"hphantom"
        |"vphantom"|"label"|"tag"|"color"|"textcolor")
}
pub(super) fn blackboard(value: &str) -> Option<&'static str> {
    Some(match value {
        "R"=>"ℝ","C"=>"ℂ","N"=>"ℕ","Z"=>"ℤ","Q"=>"ℚ","P"=>"ℙ","H"=>"ℍ","F"=>"𝔽","E"=>"𝔼","K"=>"𝕂",
        "A"=>"𝔸","B"=>"𝔹","D"=>"𝔻","G"=>"𝔾","I"=>"𝕀","L"=>"𝕃","M"=>"𝕄","O"=>"𝕆","S"=>"𝕊","T"=>"𝕋",
        "U"=>"𝕌","V"=>"𝕍","W"=>"𝕎","X"=>"𝕏","Y"=>"𝕐","1"=>"𝟙",_=>return None,
    })
}
pub(super) fn script(value: &str, subscript: bool) -> Option<char> {
    if subscript {
        Some(match value {
            "0"=>'₀',"1"=>'₁',"2"=>'₂',"3"=>'₃',"4"=>'₄',"5"=>'₅',"6"=>'₆',"7"=>'₇',"8"=>'₈',"9"=>'₉',
            "+"=>'₊',"-"=>'₋',"="=>'₌',"("=>'₍',")"=>'₎',"a"=>'ₐ',"e"=>'ₑ',"h"=>'ₕ',"i"=>'ᵢ',"j"=>'ⱼ',
            "k"=>'ₖ',"l"=>'ₗ',"m"=>'ₘ',"n"=>'ₙ',"o"=>'ₒ',"p"=>'ₚ',"r"=>'ᵣ',"s"=>'ₛ',"t"=>'ₜ',"u"=>'ᵤ',"v"=>'ᵥ',"x"=>'ₓ',
            _=>return None,
        })
    } else {
        Some(match value {
            "0"=>'⁰',"1"=>'¹',"2"=>'²',"3"=>'³',"4"=>'⁴',"5"=>'⁵',"6"=>'⁶',"7"=>'⁷',"8"=>'⁸',"9"=>'⁹',
            "+"=>'⁺',"-"=>'⁻',"="=>'⁼',"("=>'⁽',")"=>'⁾',"n"=>'ⁿ',"i"=>'ⁱ',"T"=>'ᵀ',"H"=>'ᴴ',"A"=>'ᴬ',
            "B"=>'ᴮ',"D"=>'ᴰ',"E"=>'ᴱ',"G"=>'ᴳ',"I"=>'ᴵ',"J"=>'ᴶ',"K"=>'ᴷ',"L"=>'ᴸ',"M"=>'ᴹ',"N"=>'ᴺ',
            "O"=>'ᴼ',"P"=>'ᴾ',"R"=>'ᴿ',"U"=>'ᵁ',"V"=>'ⱽ',"W"=>'ᵂ',"a"=>'ᵃ',"b"=>'ᵇ',"c"=>'ᶜ',"d"=>'ᵈ',
            "e"=>'ᵉ',"f"=>'ᶠ',"g"=>'ᵍ',"h"=>'ʰ',"j"=>'ʲ',"k"=>'ᵏ',"l"=>'ˡ',"m"=>'ᵐ',"o"=>'ᵒ',"p"=>'ᵖ',
            "r"=>'ʳ',"s"=>'ˢ',"t"=>'ᵗ',"u"=>'ᵘ',"v"=>'ᵛ',"w"=>'ʷ',"x"=>'ˣ',"y"=>'ʸ',"z"=>'ᶻ',"*"=>'∗',
            _=>return None,
        })
    }
}

pub(super) fn is_subscript_glyph(value: &str) -> bool {
    matches!(
        value,
        "₀"|"₁"|"₂"|"₃"|"₄"|"₅"|"₆"|"₇"|"₈"|"₉"|"₊"|"₋"|"₌"|"₍"|"₎"
            |"ₐ"|"ₑ"|"ₕ"|"ᵢ"|"ⱼ"|"ₖ"|"ₗ"|"ₘ"|"ₙ"|"ₒ"|"ₚ"|"ᵣ"|"ₛ"|"ₜ"|"ᵤ"|"ᵥ"|"ₓ"
    )
}
