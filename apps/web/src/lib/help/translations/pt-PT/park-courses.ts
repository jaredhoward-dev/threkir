import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-courses',
	title: "Percursos de parques: pontos de controlo, épocas, meses e classificações",
	summary: "Como um percurso de parque cronometra a sua corrida, porque conta cada ponto de controlo, quando começam uma época e um mês e como ordenam as classificações Mais rápidos e Mais conclusões.",
	sections: [
		{
			heading: "O que é um percurso de parque",
			blocks: [
				{ type: 'p', text: "Um percurso de parque é um percurso fixo de contrarrelógio num trilho de um parque estadual ou nacional. Não há organizador nem dia de prova: corra-o quando o parque estiver aberto, e uma corrida que cubra o percurso completo é cronometrada nele. Encontre-os em **Corra quando quiser**, em [[route:/races|Provas e percursos]], com os mais próximos primeiro quando define um lugar, ou veja todos em [[route:/parks|Percursos de parques]]. Para os ver num mapa ao lado de percursos e corridas, selecione **Mapa** junto a Corra quando quiser: abre [[route:/explore|Explorar]] com os percursos de parque e as corridas visíveis. Selecione **Percursos** no topo de Provas e percursos para listar todos os percursos à parte, sem o calendário de provas. Selecione **Filtros** para filtrar por extensão, piso (estrada, trilho ou misto) e formato, ou para ocultar os percursos fechados." },
				{
					type: 'list',
					items: [
						"É um contrarrelógio, não uma prova. O trilho continua aberto a todos e ninguém o controla, por isso cumpra as regras do parque e dê passagem às outras pessoas no trilho.",
						"Cada página de percurso mostra a distância, o desnível positivo, o formato, o piso e a dificuldade, de onde vem a linha do percurso e se está aberto.",
						"No telemóvel, selecione **Correr este percurso** para abrir o gravador com o percurso carregado e prima Iniciar quando estiver na linha de partida. Na web, **Ver a rota** abre o percurso como uma rota. Nenhuma das opções aparece enquanto o percurso estiver fechado.",
						"Em **Como chegar**, na página do percurso, encontra onde estacionar, quando o percurso tem uma nota sobre isso, e as coordenadas da partida e da chegada para copiar. Quando a partida fica a uma curta caminhada do local onde chega, indica também a distância a percorrer a pé, e o mapa desenha esse trajeto com uma linha tracejada. Selecione **Como chegar ao estacionamento** (ou **Como chegar ao trilho**, quando não se conhece nenhum estacionamento) para obter as indicações até ao início desse trajeto a pé, ou **Como chegar à partida** quando o percurso começa no local onde chega.",
						"O **Guia do percurso** na página do percurso indica a partida, o sentido da corrida e as principais mudanças de direção pela ordem, com o nome do trilho. Selecione **Mostrar todos os passos** para ver cada passo, com as pontes, vaus, estradas a atravessar, mudanças de piso e subidas. É elaborado a partir de dados do mapa; enquanto ninguém o tiver verificado no parque, isso aparece acima da lista. O mesmo guia vem no ficheiro GPX do percurso.",
						"No telemóvel, os parques e percursos que abriu ficam guardados no aparelho, por isso a página de um percurso e **Correr este percurso** abrem mesmo num parque sem rede. A página indica então quando a cópia foi guardada; selecione **Atualizar** quando voltar a ter rede para carregar a versão mais recente.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Um percurso fechado não aceita tempos novos: uma corrida nele enquanto está fechado não é cronometrada, e os tempos que já tem mantêm-se nas classificações. Não o corra até reabrir. A página mostra quando o estado foi verificado pela última vez." },
			],
		},
		{
			heading: "Pontos de controlo: porque é que os atalhos nunca contam",
			blocks: [
				{ type: 'p', text: "Além da partida e da chegada, um percurso pode ter pontos de controlo pelo caminho. A sua corrida só é cronometrada se passar por todos os pontos de controlo, pela ordem, entre a partida e a chegada. Uma corrida que corta uma curva, salta um ziguezague ou atravessa pelo meio falha um ponto de controlo e não obtém tempo." },
				{ type: 'p', text: "Mantenha-se no trilho marcado. Cortar caminho danifica o trilho, e os parques consideram-no uma infração às suas regras." },
			],
		},
		{
			heading: "As épocas seguem o relógio do parque",
			blocks: [
				{ type: 'p', text: "Uma época é um ano civil no fuso horário do parque, não no seu. As classificações recomeçam à meia-noite de 1 de janeiro onde o parque fica." },
				{ type: 'p', text: "Por exemplo, uma corrida que começa às 22:00 de 31 de dezembro num parque da Virgínia conta para esse ano, mesmo que o seu telemóvel esteja num fuso horário em que já é 1 de janeiro." },
			],
		},
		{
			heading: "A classificação Mais rápidos",
			blocks: [
				{
					type: 'list',
					items: [
						"**Mais rápidos** ordena cada corredor pelo seu melhor tempo no percurso. Aparece uma vez, com a sua melhor corrida.",
						"Por predefinição mostra este ano. Selecione **Este mês** para ver o mês até agora, ou **Desde sempre** para ver os melhores tempos de sempre.",
						"Filtre por género ou escalão etário. O filtro de idade só inclui quem deu consentimento de dados de saúde, por isso a classificação filtrada pode ser mais curta do que a classificação completa.",
					],
				},
			],
		},
		{
			heading: "A classificação Mais conclusões",
			blocks: [
				{ type: 'p', text: "**Mais conclusões** premeia os habituais. Conta os dias em que concluiu o percurso, no fuso horário do parque, por isso várias voltas no mesmo dia contam como uma." },
			],
		},
		{
			heading: "Meses: uma classificação nova todos os meses",
			blocks: [
				{ type: 'p', text: "As duas classificações também funcionam mês a mês. Um mês é um mês civil no fuso horário do parque, da meia-noite do dia 1 à meia-noite do dia 1 do mês seguinte, por isso uma corrida às 23:30 de 31 de outubro na hora do parque conta para outubro." },
				{
					type: 'list',
					items: [
						"Selecione **Este mês** para ver o mês até agora, e use as setas junto ao nome do mês para recuar a meses anteriores.",
						"Cada percurso na página de um parque mostra quantas pessoas o correram este mês.",
						"Um tempo num percurso de parque, na página da sua corrida, mostra o lugar nesse mês e nesse ano, por exemplo N.º 2 em novembro, n.º 9 em 2026. O autocolante **Percurso de parque** de uma imagem partilhada mostra o lugar do mês, e também o do ano quando está entre os 10 primeiros.",
						"Quando termina um mês na hora do parque, recebe na caixa de entrada uma mensagem com o seu melhor tempo desse mês em cada percurso que correu. Desligue-a com **Meses nos percursos de parque**: na web, em [[route:/settings/notifications|Notificações]]; na app do telemóvel, em **Notificações**, no separador **Tu**.",
						"As medalhas de meses de parque contam os meses em que concluiu um percurso de parque, aos 3, 6, 12 e 24 meses. Contam conclusões, nunca lugares.",
					],
				},
			],
		},
		{
			heading: "Quem aparece nas classificações",
			blocks: [
				{
					type: 'list',
					items: [
						"Tem de ter sessão iniciada para ver as classificações. Sem sessão iniciada, a página do percurso continua a mostrar o percurso e um link **Iniciar sessão**.",
						"O tempo de uma corrida que os outros não podem ver não lhes é mostrado.",
						"Não vê as pessoas que bloqueou, e elas não o veem a si.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Uma corrida é comparada com os percursos de parque nos nossos servidores pouco depois de ser guardada ou importada, a partir de qualquer dispositivo. Um novo tempo pode demorar alguns minutos a aparecer numa classificação." },
			],
		},
		{
			heading: "Corridas de grupo num percurso",
			blocks: [
				{ type: 'p', text: "Um clube pode fazer a sua corrida de grupo num percurso de parque, e o mesmo pode fazer quem publica uma corrida de grupo. Ao criar ou editar uma corrida em grupo ou um evento de ciclismo, use **Corre-se num percurso de parque** para encontrar um percurso aberto pelo nome dele ou do parque, e escolha-o. O percurso fica ligado ao evento, não é copiado para ele: deixe Distância em branco e o evento mostra o comprimento do percurso." },
				{
					type: 'list',
					items: [
						"Ao escolher um percurso, vê também as regras do parque: correr em grupo ou fazer um evento num parque pode exigir uma autorização do parque, por isso informe-se junto do parque antes de ir.",
						"Só pode escolher um percurso aberto. Se fechar mais tarde, o evento mantém a ligação e indica que o percurso está fechado, ou quando termina um encerramento sazonal.",
						"A página do evento indica o percurso e abre a página dele. **Tempos no percurso nesta corrida** lista os tempos que as pessoas que vão à corrida fizeram no percurso, desde 30 minutos antes da partida até 2 horas depois. São tempos, não classificações de prova, e só vê os tempos das corridas que tem permissão para ver.",
						"Numa corrida semanal, a lista mantém os tempos da última corrida durante um dia e depois passa para a semana seguinte.",
						"A página de um percurso lista as próximas cinco corridas de grupo nele em **Corridas de grupo neste percurso**, e a página de um parque lista as do parque em **Corridas de grupo neste parque**. Quando há mais de cinco, um botão por baixo da lista mostra as seguintes.",
						"Para mudar o percurso mais tarde, edite o evento, ou selecione **Remover percurso** para o retirar. Quem organiza encontra **Editar evento** no menu **Ações do evento**, no topo do evento, na web, e no ecrã do evento no telemóvel.",
					],
				},
			],
		},
	],
	sources: {
		title: "80ff9e4c22672c3e",
		summary: "a8d0d3cdf47ef5c6",
		"s0.heading": "216fc084817bfda9",
		"s0.b0": "948ba3f995a9f25f",
		"s0.b1.i0": "a8567bc2512800d1",
		"s0.b1.i1": "420575263613791d",
		"s0.b1.i2": "cdd14254d41b3936",
		"s0.b1.i3": "06067d4da64a322e",
		"s0.b1.i4": "c6f67a9d44f77cb6",
		"s0.b1.i5": "8d618d5860d1883c",
		"s0.b2": "a9aa6fec9968fc90",
		"s1.heading": "0026d1ddae689c8a",
		"s1.b0": "f00cd3cca5bfc92f",
		"s1.b1": "36e6dc7fd586b7d7",
		"s2.heading": "5ba4de4e9cb351a4",
		"s2.b0": "f5cb979a283038fa",
		"s2.b1": "6afb246fc0e80841",
		"s3.heading": "f90c634a3c69c00f",
		"s3.b0.i0": "8bab47facf52e4fd",
		"s3.b0.i1": "01322b98d3fa4762",
		"s3.b0.i2": "b2bbf4b61f684baf",
		"s4.heading": "d62c88ea85d104ce",
		"s4.b0": "23512913978ca5c1",
		"s5.heading": "2158104d68549d3e",
		"s5.b0": "f8cebd1b6b6f6d5c",
		"s5.b1.i0": "95832d49c27d961e",
		"s5.b1.i1": "e5fd55e453a25d9a",
		"s5.b1.i2": "0220ee50a2c3ffc2",
		"s5.b1.i3": "3c988cac91d6d886",
		"s5.b1.i4": "9f0fedf00dcae221",
		"s6.heading": "b119ed9eec93efe3",
		"s6.b0.i0": "bee88a50dcbbbfa2",
		"s6.b0.i1": "25229437ce8179b8",
		"s6.b0.i2": "c95241619d2e3582",
		"s6.b1": "f0b47eeb5f542fe4",
		"s7.heading": "ca2114b702b37595",
		"s7.b0": "ac39ab249e465be7",
		"s7.b1.i0": "94e5f1344e425f79",
		"s7.b1.i1": "d8d448d6b0029205",
		"s7.b1.i2": "ffe0c2cbcc6240ad",
		"s7.b1.i3": "d9ebdfe0790f24f8",
		"s7.b1.i4": "960dc887efdc98d4",
		"s7.b1.i5": "c2e8cbad9e10d6ca",
	},
};
